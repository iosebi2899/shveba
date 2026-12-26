import AppKit
import MetalKit
import MetalPerformanceShaders

/// Draws one screen's water: drops into a height field, trails into the mist, then the whole scene.
final class WaterRenderer: NSObject, MTKViewDelegate {
    /// Matches `Uniforms` in Water.metal.
    private struct Uniforms {
        var pixels: SIMD2<Float>
        var wallpaperScale: SIMD2<Float>
        var aspect: Float
        var front: Float
        var hole: Float
        var time: Float
        var still: Float
        var opacity: Float
        var decay: Float
        var rain: Float
        var yuv: Float
        var cellCount: UInt32
        /// Where each ripple began, and its age in seconds.
        var ripples: (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    }

    /// Matches `Cell` in Water.metal.
    private struct Cell {
        var origin: SIMD2<Float>
        var size: SIMD2<Float>
        var from: UInt32
        var to: UInt32
        var progress: Float
        var pad: Float = 0
    }

    private struct Digit {
        var from = Glyphs.blank
        var to = Glyphs.blank
        var changedAt = -Float.infinity
    }

    static let arrival: Float = 2.0
    static let departure: Float = 1.5
    /// Where the clock's center sits and how tall its digits are, in screen heights.
    static let clockCenter: Float = 0.245
    static let clockHeight: Float = 0.165
    private static let morph: Float = 0.62
    private static let framesInFlight = 3

    private let resources: WaterResources
    /// The still picture. A video replaces it with its first frame, and its memory is given back.
    private var sharp: MTLTexture?
    private let imageAspect: Float
    /// What the drawn colors mean, for the layer that shows them.
    let colorSpace: CGColorSpace
    private let mist, field, trails: MTLTexture
    private let buffers: [MTLBuffer]
    private let available = DispatchSemaphore(value: framesInFlight)
    private let pixels: SIMD2<Float>
    private let isStill: Bool
    private let isRaining: Bool
    private let video: AerialVideo?
    private var ripples = [SIMD4<Float>](repeating: SIMD4(0, 0, 100, 0), count: 3)
    private var nextRipple = WaterRenderer.arrival + 0.8

    private var simulation: DropSimulation
    private var frame = 0
    private var time: Float = 0
    private var lastTimestamp: CFTimeInterval?
    private var leavingAt: Float?
    private var digits = [Digit](repeating: Digit(), count: 5)
    private var clockOffset: Float?

    init?(resources: WaterResources, image: CGImage, video: AerialVideo? = nil, pixels: CGSize, isStill: Bool, isRaining: Bool) {
        let width = Int(pixels.width), height = Int(pixels.height)
        let device = resources.device
        let colorSpace = video?.colorSpace ?? BackdropImage.colorSpace
        func surface(_ divisor: Int) -> MTLTexture? {
            // Without rain these stay empty, so a single pixel is enough.
            let d = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .r16Float, width: isRaining ? width / divisor : 1, height: isRaining ? height / divisor : 1, mipmapped: false)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            return device.makeTexture(descriptor: d)
        }
        guard let commands = resources.queue.makeCommandBuffer(),
              let (sharp, mist) = Self.makeBackdrop(image, colorSpace, device, commands),
              let field = surface(2), let trails = surface(4) else { return nil }
        let clear = MTLRenderPassDescriptor()
        clear.colorAttachments[0].texture = trails
        clear.colorAttachments[0].loadAction = .clear
        commands.makeRenderCommandEncoder(descriptor: clear)?.endEncoding()
        commands.commit()

        let length = (DropSimulation.capacity + 64) * MemoryLayout<DropInstance>.stride
        buffers = (0..<Self.framesInFlight).compactMap { _ in device.makeBuffer(length: length, options: .storageModeShared) }
        guard buffers.count == Self.framesInFlight else { return nil }

        self.resources = resources
        self.sharp = sharp
        imageAspect = Float(image.width) / Float(image.height)
        self.mist = mist
        self.field = field
        self.trails = trails
        self.isStill = isStill
        self.colorSpace = colorSpace
        self.isRaining = isRaining
        self.video = video
        self.pixels = SIMD2(Float(width), Float(height))
        simulation = DropSimulation(aspect: Float(width) / Float(height), isStill: isStill, isRaining: isRaining) { distance in
            isStill ? 0 : Self.arrival * pow(distance / Self.reach, 1 / 2.2)
        }
    }

    /// Shows up to five characters, such as "0:20" or "10:42". Changed digits flow into the new ones.
    func show(_ text: String) {
        let characters = [Character](repeating: " ", count: max(0, 5 - text.count)) + Array(text)
        for (i, character) in characters.suffix(5).enumerated() {
            let index = Glyphs.index(of: character)
            guard index != digits[i].to else { continue }
            digits[i] = Digit(from: digits[i].to, to: index, changedAt: time)
        }
    }

    func leave() { if leavingAt == nil { leavingAt = time } }

    // MARK: Frames

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let now = CACurrentMediaTime()
        let dt = Float(min(1.0 / 20, now - (lastTimestamp ?? now)))
        lastTimestamp = now
        guard let descriptor = view.currentRenderPassDescriptor, let drawable = view.currentDrawable else { return }
        render(into: descriptor, dt: dt) { $0.present(drawable) }
    }

    @discardableResult
    func render(into output: MTLRenderPassDescriptor, dt: Float, beforeCommit: (MTLCommandBuffer) -> Void = { _ in }) -> MTLCommandBuffer? {
        guard let commands = resources.queue.makeCommandBuffer() else { return nil }
        available.wait()
        let available = available
        commands.addCompletedHandler { @Sendable _ in available.signal() }

        time += dt
        simulation.step(dt)
        stepRipples(dt)
        let videoFrame = video?.frame()
        if videoFrame != nil { sharp = nil }
        frame = (frame + 1) % Self.framesInFlight
        let buffer = buffers[frame]
        let all = buffer.contents().bindMemory(to: DropInstance.self, capacity: DropSimulation.capacity + 64)
        let counts = simulation.write(drops: all, trails: all + DropSimulation.capacity)
        var uniforms = makeUniforms(dt: dt)
        uniforms.yuv = videoFrame?.chroma == nil ? 0 : 1
        var cells = makeCells(dt: dt)
        uniforms.cellCount = UInt32(cells.count)

        func pass(_ texture: MTLTexture, _ load: MTLLoadAction, _ body: (MTLRenderCommandEncoder) -> Void) {
            let descriptor = MTLRenderPassDescriptor()
            descriptor.colorAttachments[0].texture = texture
            descriptor.colorAttachments[0].loadAction = load
            descriptor.colorAttachments[0].storeAction = .store
            guard let encoder = commands.makeRenderCommandEncoder(descriptor: descriptor) else { return }
            body(encoder)
            encoder.endEncoding()
        }
        func draw(_ encoder: MTLRenderCommandEncoder, _ pipeline: MTLRenderPipelineState, from first: Int, count: Int) {
            guard count > 0 else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.setVertexBuffer(buffer, offset: first * MemoryLayout<DropInstance>.stride, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        }
        if isRaining { pass(field, .clear) { draw($0, resources.drops, from: 0, count: counts.drops) } }
        if isRaining { pass(trails, .load) { encoder in
            encoder.setRenderPipelineState(resources.fade)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            draw(encoder, resources.stamps, from: DropSimulation.capacity, count: counts.trails)
        } }
        if let encoder = commands.makeRenderCommandEncoder(descriptor: output) {
            encoder.setRenderPipelineState(resources.scene)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            encoder.setFragmentBytes(&cells, length: MemoryLayout<Cell>.stride * cells.count, index: 1)
            encoder.setFragmentTextures([videoFrame?.picture ?? sharp, mist, field, trails, resources.glyphs, videoFrame?.chroma ?? mist], range: 0..<6)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        beforeCommit(commands)
        commands.commit()
        return commands
    }

    // MARK: Per-frame values

    /// How far the waves travel: past the corner of an ultrawide screen.
    private static let reach: Float = 1.5

    private func makeUniforms(dt: Float) -> Uniforms {
        // Starts as a small drop, then rushes outwards.
        let front = Self.reach * pow(time / Self.arrival, 2.2)
        let leaving = leavingAt.map { min(1, (time - $0) / Self.departure) } ?? 0
        let opacity = isStill ? min(1, time / 0.8) * (1 - leaving) : 1
        let image = imageAspect, aspect = pixels.x / pixels.y
        return Uniforms(
            pixels: pixels,
            wallpaperScale: image > aspect ? SIMD2(aspect / image, 1) : SIMD2(1, image / aspect),
            aspect: aspect, front: front, hole: isStill ? 0 : Self.reach * pow(leaving, 2.2), time: time,
            still: isStill ? 1 : 0, opacity: opacity, decay: exp(-dt / 7), rain: isRaining ? 1 : 0, yuv: 0, cellCount: 0,
            ripples: (ripples[0], ripples[1], ripples[2]))
    }

    /// Now and then an unseen drop lands and a ring crosses the water.
    private func stepRipples(_ dt: Float) {
        for i in ripples.indices { ripples[i].z += dt }
        guard !isStill, time > nextRipple, let oldest = ripples.indices.max(by: { ripples[$0].z < ripples[$1].z }) else { return }
        nextRipple = time + .random(in: 3.0...4.6)
        ripples[oldest] = SIMD4(.random(in: 0.1...0.9) * pixels.x / pixels.y, .random(in: 0.35...0.85), 0, 0)
    }

    private func makeCells(dt: Float) -> [Cell] {
        let em = Self.clockHeight / Float(Glyphs.digitHeight)
        let size = SIMD2(Float(Glyphs.tile.width), Float(Glyphs.tile.height)) * em
        // The colon's slot is narrow. A blank leading digit gives up its room, and the rest glide to the center.
        let advances = digits.map { Float(Glyphs.advance($0.to)) * em }
        let blankWidth = zip(digits, advances).reduce(Float(0)) { $1.0.to == Glyphs.blank ? $0 + $1.1 : $0 }
        let offset = (clockOffset ?? blankWidth) + (blankWidth - (clockOffset ?? blankWidth)) * min(1, dt * 6)
        clockOffset = offset

        var x = pixels.x / pixels.y / 2 - (advances.reduce(0, +) + offset) / 2
        return zip(digits, advances).map { digit, advance in
            defer { x += advance }
            let t = isStill ? 1 : min(1, max(0, (time - digit.changedAt) / Self.morph))
            return Cell(origin: SIMD2(x + advance / 2 - size.x / 2, Self.clockCenter - size.y / 2), size: size,
                        from: UInt32(t >= 1 ? digit.to : digit.from), to: UInt32(digit.to), progress: t * t * (3 - 2 * t))
        }
    }

    // MARK: Backdrop

    private static func makeBackdrop(_ image: CGImage, _ colorSpace: CGColorSpace, _ device: MTLDevice, _ commands: MTLCommandBuffer) -> (MTLTexture, MTLTexture)? {
        func texture(_ width: Int, _ height: Int, mipmapped: Bool) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: mipmapped)
            d.usage = [.shaderRead, .shaderWrite, .renderTarget]
            return device.makeTexture(descriptor: d)
        }
        let width = image.width, height = image.height
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: colorSpace, bitmapInfo: info),
              let sharp = texture(width, height, mipmapped: true) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        sharp.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: width * 4)

        let smallWidth = 640, smallHeight = max(1, 640 * height / width)
        guard let small = texture(smallWidth, smallHeight, mipmapped: false), let mist = texture(smallWidth, smallHeight, mipmapped: false) else { return nil }
        let blit = commands.makeBlitCommandEncoder()
        blit?.generateMipmaps(for: sharp)
        blit?.endEncoding()
        MPSImageBilinearScale(device: device).encode(commandBuffer: commands, sourceTexture: sharp, destinationTexture: small)
        let blur = MPSImageGaussianBlur(device: device, sigma: 9)
        blur.edgeMode = .clamp
        blur.encode(commandBuffer: commands, sourceTexture: small, destinationTexture: mist)
        return (sharp, mist)
    }
}
