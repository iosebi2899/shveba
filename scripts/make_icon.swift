// Draws Resources/AppIcon.icns. Run from the project folder: swift scripts/make_icon.swift
import AppKit
import SwiftUI

struct Icon: View {
    var body: some View {
        ZStack {
            MeshGradient(width: 3, height: 3,
                         points: [[0, 0], [0.5, 0], [1, 0], [0, 0.5], [0.45, 0.4], [1, 0.5], [0, 1], [0.5, 1], [1, 1]],
                         colors: [.init(red: 0.45, green: 0.87, blue: 0.95), .init(red: 0.24, green: 0.70, blue: 0.93), .init(red: 0.12, green: 0.48, blue: 0.86),
                                  .init(red: 0.25, green: 0.74, blue: 0.90), .init(red: 0.52, green: 0.90, blue: 0.93), .init(red: 0.07, green: 0.38, blue: 0.75),
                                  .init(red: 0.07, green: 0.42, blue: 0.74), .init(red: 0.05, green: 0.31, blue: 0.66), .init(red: 0.03, green: 0.16, blue: 0.44)])
            Circle().fill(.black.opacity(0.30)).frame(width: 450).blur(radius: 34).offset(x: 14, y: 46)
            // A drop shows its surroundings upside down: dark above, bright below.
            Circle()
                .fill(LinearGradient(colors: [.init(red: 0.04, green: 0.28, blue: 0.60), .init(red: 0.20, green: 0.66, blue: 0.88), .init(red: 0.80, green: 0.98, blue: 1)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 34).blur(radius: 20).clipShape(.circle))
                .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.08), .white.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 6))
                .overlay(Ellipse().fill(.white).frame(width: 118, height: 74).blur(radius: 3).rotationEffect(.degrees(-38)).offset(x: -112, y: -128))
                .overlay(Ellipse().fill(.white.opacity(0.55)).frame(width: 220, height: 60).blur(radius: 24).offset(x: 40, y: 170))
                .frame(width: 470)
        }
        .frame(width: 824, height: 824)
        .clipShape(.rect(cornerRadius: 186, style: .continuous))
        .shadow(color: .black.opacity(0.28), radius: 12, y: 10)
        .frame(width: 1024, height: 1024)
    }
}

let image = MainActor.assumeIsolated { ImageRenderer(content: Icon()).cgImage! }
let set = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID()).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let side = points * scale
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
            .write(to: set.appending(path: "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
    }
}
let tool = Process()
tool.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
exit(tool.terminationStatus)
