// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DeskJanitor",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "DeskJanitorCore", targets: ["DeskJanitorCore"]),
        .executable(name: "DeskJanitorApp", targets: ["DeskJanitorApp"])
    ],
    targets: [
        .target(
            name: "DeskJanitorCore"
        ),
        .executableTarget(
            name: "DeskJanitorApp",
            dependencies: ["DeskJanitorCore"]
        ),
        .testTarget(
            name: "DeskJanitorCoreTests",
            dependencies: ["DeskJanitorCore"]
        )
    ]
)
