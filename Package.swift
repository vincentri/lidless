// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Lidless",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "LidlessCore"),
        .executableTarget(name: "Lidless", dependencies: ["LidlessCore"]),
        .executableTarget(name: "lidless-helper", dependencies: ["LidlessCore"]),
        .testTarget(name: "LidlessCoreTests", dependencies: ["LidlessCore"]),
    ]
)
