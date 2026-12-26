import Metal

/// The compiled shaders and glyphs. They are built just before a break and freed after it,
/// so the app holds no GPU memory while it waits.
nonisolated final class WaterResources: @unchecked Sendable {
    enum Failure: Error { case noDevice, noShader, noGlyphs }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let drops, stamps, fade, scene: MTLRenderPipelineState
    let glyphs: MTLTexture

    @MainActor private static var loading: Task<WaterResources, Error>?

    @MainActor static func preload() { _ = shared() }
    @MainActor static func load() async throws -> WaterResources { try await shared().value }
    @MainActor static func release() { loading = nil }

    @MainActor private static func shared() -> Task<WaterResources, Error> {
        if let loading { return loading }
        let task = Task.detached(priority: .userInitiated) { try WaterResources() }
        loading = task
        return task
    }

    private init() throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Failure.noDevice }
        guard let url = Bundle.main.url(forResource: "Water", withExtension: "metal") else { throw Failure.noShader }
        let library = try device.makeLibrary(source: String(contentsOf: url, encoding: .utf8), options: nil)

        func pipeline(_ vertex: String, _ fragment: String, _ format: MTLPixelFormat,
                      _ blend: ((MTLRenderPipelineColorAttachmentDescriptor) -> Void)? = nil) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = format
            if let blend { color.isBlendingEnabled = true; blend(color) }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        self.device = device
        self.queue = queue
        drops = try pipeline("dropVertex", "dropFragment", .r16Float) { $0.sourceRGBBlendFactor = .one; $0.destinationRGBBlendFactor = .one }
        stamps = try pipeline("dropVertex", "dropFragment", .r16Float) { $0.rgbBlendOperation = .max }
        fade = try pipeline("screenVertex", "fadeFragment", .r16Float) { $0.sourceRGBBlendFactor = .zero; $0.destinationRGBBlendFactor = .sourceAlpha }
        scene = try pipeline("screenVertex", "sceneFragment", .bgra8Unorm)
        guard let glyphs = Glyphs.makeTexture(device, queue) else { throw Failure.noGlyphs }
        self.glyphs = glyphs
    }
}
