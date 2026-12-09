// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PigeonKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "PigeonKit", targets: [
            "PigeonCore", "PigeonAPI", "PigeonSidebar", "PigeonChat", "PigeonSummary", "PigeonInspector",
        ]),
    ],
    targets: [
        .target(name: "PigeonCore"),
        .target(name: "PigeonAPI", dependencies: ["PigeonCore"]),
        .target(name: "PigeonSidebar", dependencies: ["PigeonCore"]),
        .target(name: "PigeonChat", dependencies: ["PigeonCore"]),
        .target(name: "PigeonSummary", dependencies: ["PigeonCore"]),
        .target(name: "PigeonInspector", dependencies: ["PigeonCore"]),
        .testTarget(name: "PigeonCoreTests", dependencies: ["PigeonCore"]),
        .testTarget(name: "PigeonAPITests", dependencies: ["PigeonAPI"]),
    ]
)
