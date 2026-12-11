// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "overnight",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "OvernightCore", targets: ["OvernightCore"]),
        .executable(name: "overnight-bridge", targets: ["overnight-bridge"]),
        .executable(name: "overnight", targets: ["overnight"]),
    ],
    targets: [
        // Pure logic: models, parsing, policy. No UI, no root, no network.
        .target(name: "OvernightCore"),
        // macOS adapters: pmset, battery/heat, XPC. Thin, and tested against the real system.
        .target(name: "OvernightSystem", dependencies: ["OvernightCore"]),
        // The tiny program Claude Code runs as a hook.
        .executableTarget(name: "overnight-bridge", dependencies: ["OvernightCore"]),
        .executableTarget(name: "overnight", dependencies: ["OvernightCore"]),
        // The root helper (launchd + SMAppService). Refuses to run unless root and team-signed.
        .executableTarget(name: "overnight-helper", dependencies: ["OvernightCore", "OvernightSystem"]),
        // Overnight.app's main executable (copied in as Contents/MacOS/Overnight by scripts/build-app.sh).
        .executableTarget(name: "OvernightApp", dependencies: ["OvernightCore", "OvernightSystem"]),
        // Fakes shared by both test targets (not part of any product).
        .target(name: "OvernightTestSupport", dependencies: ["OvernightCore"]),
        .testTarget(name: "OvernightSystemTests", dependencies: ["OvernightSystem", "OvernightCore", "OvernightTestSupport", "overnight-bridge"]),
        .testTarget(name: "OvernightCoreTests", dependencies: ["OvernightCore", "OvernightTestSupport"]),
        // Several real components wired together (no fakes between them).
        // Depends on overnight-bridge so the binary is built before these tests run.
        .testTarget(name: "IntegrationTests", dependencies: ["OvernightCore", "OvernightTestSupport", "overnight-bridge", "overnight", "overnight-helper", "OvernightApp"]),
    ]
)
