// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PigeonKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PigeonKit", targets: ["PigeonCore", "PigeonHTTP", "PigeonMailboxes", "PigeonMessage"]),
    ],
    targets: [
        .target(name: "PigeonCore"),
        .target(name: "PigeonHTTP", dependencies: ["PigeonCore"]),
        .target(name: "PigeonMailboxes", dependencies: ["PigeonCore"]),
        .target(name: "PigeonMessage", dependencies: ["PigeonCore"]),
        .testTarget(name: "PigeonCoreTests", dependencies: ["PigeonCore"]),
        .testTarget(name: "PigeonHTTPTests", dependencies: ["PigeonHTTP"]),
    ]
)
