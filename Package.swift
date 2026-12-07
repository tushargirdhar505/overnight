// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "lidless",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LidlessCore", targets: ["LidlessCore"]),
    ],
    targets: [
        // Pure logic: models, parsing, policy. No UI, no root, no network.
        .target(name: "LidlessCore"),
        .testTarget(name: "LidlessCoreTests", dependencies: ["LidlessCore"]),
    ]
)
