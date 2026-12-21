// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EngFix",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "EngFixCore"),
        .executableTarget(name: "EngFix", dependencies: ["EngFixCore"]),
        .testTarget(name: "EngFixCoreTests", dependencies: ["EngFixCore"]),
    ]
)
