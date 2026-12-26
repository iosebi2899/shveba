import AppKit
import AVFoundation
import CoreVideo
import Darwin
import Metal

/// The aerial video set as the desktop picture. macOS reports only a stand-in image for these, so the file is
/// found the way `lsof` would: it is the one the system's wallpaper process has open. No permission is needed.
enum AerialWallpaper {
    static var current: URL? {
        var pids = [pid_t](repeating: 0, count: 8192)
        let count = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        for pid in pids.prefix(max(0, count)) {
            var name = [UInt8](repeating: 0, count: 256)
            let length = Int(proc_name(pid, &name, UInt32(name.count)))
            guard String(decoding: name.prefix(max(0, length)), as: UTF8.self).hasPrefix("WallpaperAerials") else { continue }
            if let path = openFiles(of: pid).first(where: { $0.hasSuffix(".mov") }) { return URL(fileURLWithPath: path) }
        }
        return nil
    }

    private static func openFiles(of pid: pid_t) -> [String] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        var files = [proc_fdinfo](repeating: proc_fdinfo(), count: 1024)
        let bytes = Int(proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &files, Int32(files.count * stride)))
        return files.prefix(max(0, bytes) / stride).filter { $0.proc_fdtype == UInt32(PROX_FDTYPE_VNODE) }.compactMap { file in
            var info = vnode_fdinfowithpath()
            let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            guard proc_pidfdinfo(pid, file.proc_fd, PROC_PIDFDVNODEPATHINFO, &info, size) == size else { return nil }
            return withUnsafeBytes(of: &info.pvip.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
    }
}

/// Plays an aerial and hands its frames to Metal. One player serves every display.
final class AerialVideo {
    /// RGB in `picture`, or brightness there and color in `chroma`.
    struct Frame {
        let picture: MTLTexture
        let chroma: MTLTexture?
    }

    let poster: CGImage
    let colorSpace: CGColorSpace
    private let player: AVPlayer
    private let output: AVPlayerItemVideoOutput
    private var cache: CVMetalTextureCache?
    /// The newest frames, kept until the GPU is certain to be done with them.
    private var frames: [[CVMetalTexture]] = []
    private var loop: NSObjectProtocol?

    init?(url: URL, device: MTLDevice) async {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds, duration > 0 else { return nil }
        // Each break opens on a different stretch of the flight.
        let start = CMTime(seconds: .random(in: 0...(duration * 0.6)), preferredTimescale: 600)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        guard let poster = try? await generator.image(at: start).image else { return nil }
        self.poster = poster

        // Frames in the decoder's own format cost far less than converted ones, and the shader turns them into
        // RGB. HDR and other unusual footage is left to the system to convert.
        let native = await Self.nativeColorSpace(of: asset)
        colorSpace = native ?? BackdropImage.colorSpace
        output = AVPlayerItemVideoOutput(outputSettings: native != nil ? [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ] : [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_P3_D65,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
        ])
        let item = AVPlayerItem(asset: asset)
        item.add(output)
        player = AVPlayer(playerItem: item)
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.preventsDisplaySleepDuringVideoPlayback = false
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        let player = player
        loop = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { _ in
            MainActor.assumeIsolated { player.seek(to: .zero) }
        }
        await player.seek(to: start, toleranceBefore: .zero, toleranceAfter: .positiveInfinity)
    }

    func play() { player.play() }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let loop { NotificationCenter.default.removeObserver(loop) }
        loop = nil
    }

    /// The frame to draw now, or nil until the first one has been decoded.
    func frame() -> Frame? {
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        if output.hasNewPixelBuffer(forItemTime: time), let cache,
           let buffer = output.pixelBufferAndDisplayTime(forItemTime: time).0 {
            func plane(_ index: Int, _ format: MTLPixelFormat, of buffer: CVPixelBuffer) -> CVMetalTexture? {
                let isPlanar = CVPixelBufferIsPlanar(buffer)
                var texture: CVMetalTexture?
                CVMetalTextureCacheCreateTextureFromImage(
                    nil, cache, buffer, nil, format,
                    isPlanar ? CVPixelBufferGetWidthOfPlane(buffer, index) : CVPixelBufferGetWidth(buffer),
                    isPlanar ? CVPixelBufferGetHeightOfPlane(buffer, index) : CVPixelBufferGetHeight(buffer), index, &texture)
                return texture
            }
            var planes: [CVMetalTexture] = []
            buffer.withUnsafeBuffer { buffer in
                planes = CVPixelBufferIsPlanar(buffer)
                    ? [plane(0, .r16Unorm, of: buffer), plane(1, .rg16Unorm, of: buffer)].compactMap(\.self)
                    : [plane(0, .bgra8Unorm, of: buffer)].compactMap(\.self)
            }
            if !planes.isEmpty { frames = frames.suffix(2) + [planes] }
        }
        guard let planes = frames.last, let picture = CVMetalTextureGetTexture(planes[0]) else { return nil }
        return Frame(picture: picture, chroma: planes.count > 1 ? CVMetalTextureGetTexture(planes[1]) : nil)
    }

    /// The color space for footage the shader can convert, or nil when the system should do it.
    private static func nativeColorSpace(of asset: AVURLAsset) async -> CGColorSpace? {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let format = try? await track.load(.formatDescriptions).first else { return nil }
        func tag(_ key: CFString) -> String? { CMFormatDescriptionGetExtension(format, extensionKey: key) as? String }
        guard tag(kCMFormatDescriptionExtension_YCbCrMatrix) == kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String else { return nil }
        let isP3 = tag(kCMFormatDescriptionExtension_ColorPrimaries) == kCMFormatDescriptionColorPrimaries_P3_D65 as String
        guard isP3 || tag(kCMFormatDescriptionExtension_ColorPrimaries) == kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String else { return nil }
        let transfer = tag(kCMFormatDescriptionExtension_TransferFunction)
        if transfer == kCMFormatDescriptionTransferFunction_sRGB as String {
            return CGColorSpace(name: isP3 ? CGColorSpace.displayP3 : CGColorSpace.sRGB)
        }
        if transfer == kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String, !isP3 {
            return CGColorSpace(name: CGColorSpace.itur_709)
        }
        return nil
    }
}
