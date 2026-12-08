// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "lidless",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LidlessCore", targets: ["LidlessCore"]),
        .executable(name: "lidless-bridge", targets: ["lidless-bridge"]),
        .executable(name: "lidless", targets: ["lidless"]),
    ],
    targets: [
        // Pure logic: models, parsing, policy. No UI, no root, no network.
        .target(name: "LidlessCore"),
        // macOS adapters: pmset, battery/heat, XPC. Thin, and tested against the real system.
        .target(name: "LidlessSystem", dependencies: ["LidlessCore"]),
        // The tiny program Claude Code runs as a hook.
        .executableTarget(name: "lidless-bridge", dependencies: ["LidlessCore"]),
        .executableTarget(name: "lidless", dependencies: ["LidlessCore"]),
        // The root helper (launchd + SMAppService). Refuses to run unless root and team-signed.
        .executableTarget(name: "lidless-helper", dependencies: ["LidlessCore", "LidlessSystem"]),
        // Lidless.app's main executable (copied in as Contents/MacOS/Lidless by scripts/build-app.sh).
        .executableTarget(name: "LidlessApp", dependencies: ["LidlessCore", "LidlessSystem"]),
        // Fakes shared by both test targets (not part of any product).
        .target(name: "LidlessTestSupport", dependencies: ["LidlessCore"]),
        .testTarget(name: "LidlessSystemTests", dependencies: ["LidlessSystem", "LidlessCore", "LidlessTestSupport", "lidless-bridge"]),
        .testTarget(name: "LidlessCoreTests", dependencies: ["LidlessCore", "LidlessTestSupport"]),
        // Several real components wired together (no fakes between them).
        // Depends on lidless-bridge so the binary is built before these tests run.
        .testTarget(name: "IntegrationTests", dependencies: ["LidlessCore", "LidlessTestSupport", "lidless-bridge", "lidless", "lidless-helper", "LidlessApp"]),
    ]
)
