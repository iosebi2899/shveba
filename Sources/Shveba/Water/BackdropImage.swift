import AppKit
import ImageIO
import SwiftUI

/// Finds or paints the picture behind the water.
enum BackdropImage {
    static let colorSpace = CGColorSpace(name: CGColorSpace.displayP3)!

    static func make(_ backdrop: Backdrop, for screen: NSScreen) -> CGImage? {
        switch backdrop {
        case .wallpaper: wallpaper(for: screen) ?? painted(lagoon)
        case .lagoon: painted(lagoon)
        case .dusk: painted(dusk)
        }
    }

    /// The aerial to play, when the desktop shows one. macOS then reports its default picture instead.
    static func aerial(for screen: NSScreen) -> URL? {
        let reported = NSWorkspace.shared.desktopImageURL(for: screen)
        return reported == nil || reported?.lastPathComponent == "DefaultDesktop.heic" ? AerialWallpaper.current : nil
    }

    private static func wallpaper(for screen: NSScreen) -> CGImage? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let pixels = max(screen.frame.width, screen.frame.height) * screen.backingScaleFactor
        return CGImageSourceCreateThumbnailAtIndex(source, appearanceIndex(in: source, isDark: isDark), [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(pixels, 3200),
        ] as CFDictionary)
    }

    /// Dynamic wallpapers hold several pictures and name the light and dark one in their metadata.
    private static func appearanceIndex(in source: CGImageSource, isDark: Bool) -> Int {
        guard let metadata = CGImageSourceCopyMetadataAtIndex(source, 0, nil) else { return 0 }
        for key in ["apr", "solar", "h24"] {
            guard let encoded = CGImageMetadataCopyStringValueWithPath(metadata, nil, "apple_desktop:\(key)" as CFString) as String?,
                  let data = Data(base64Encoded: encoded),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { continue }
            let entry = plist["ap"] as? [String: Any] ?? plist
            if let index = entry[isDark ? "d" : "l"] as? Int, index < CGImageSourceGetCount(source) { return index }
        }
        return 0
    }

    private static func painted(_ colors: [Color]) -> CGImage? {
        let points: [SIMD2<Float>] = [
            [0, 0], [0.5, 0], [1, 0], [0, 0.42], [0.62, 0.36], [1, 0.55], [0, 1], [0.42, 1], [1, 1],
        ]
        let renderer = ImageRenderer(content: MeshGradient(width: 3, height: 3, points: points, colors: colors).frame(width: 1600, height: 1000))
        return renderer.cgImage
    }

    private static let lagoon: [Color] = [
        Color(red: 0.02, green: 0.13, blue: 0.27), Color(red: 0.04, green: 0.33, blue: 0.50), Color(red: 0.10, green: 0.52, blue: 0.62),
        Color(red: 0.03, green: 0.32, blue: 0.46), Color(red: 0.42, green: 0.84, blue: 0.82), Color(red: 0.08, green: 0.45, blue: 0.62),
        Color(red: 0.01, green: 0.09, blue: 0.20), Color(red: 0.06, green: 0.38, blue: 0.50), Color(red: 0.02, green: 0.16, blue: 0.32),
    ]
    private static let dusk: [Color] = [
        Color(red: 0.13, green: 0.12, blue: 0.33), Color(red: 0.36, green: 0.24, blue: 0.52), Color(red: 0.80, green: 0.42, blue: 0.50),
        Color(red: 0.30, green: 0.20, blue: 0.48), Color(red: 1.00, green: 0.68, blue: 0.50), Color(red: 0.86, green: 0.45, blue: 0.46),
        Color(red: 0.06, green: 0.08, blue: 0.22), Color(red: 0.36, green: 0.20, blue: 0.42), Color(red: 0.16, green: 0.12, blue: 0.32),
    ]
}
