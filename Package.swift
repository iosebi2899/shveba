// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Shveba",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "ShvebaCore"),
        .executableTarget(
            name: "Shveba",
            dependencies: ["ShvebaCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(name: "ShvebaCoreTests", dependencies: ["ShvebaCore"]),
    ]
)
