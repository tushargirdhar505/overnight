import Foundation
import Testing
@testable import OvernightCore
import OvernightTestSupport

/// Runs the real compiled `overnight-bridge` as a child process, exactly like Claude Code does:
/// hook JSON on stdin → decision JSON on stdout + exit code.
@Suite("Integration: overnight-bridge binary")
struct BridgeBinaryTests {

    struct Result {
        let stdout: String
        let stderr: String
        let exitCode: Int32
        let elapsed: Duration
    }

    /// The built executable sits next to IntegrationTests.xctest in SwiftPM's products folder.
    /// `Bundle(for:)` on a class from this test module finds that .xctest wherever the build put it.
    static let binary: URL = Bundle(for: BundleMarker.self).bundleURL
        .deletingLastPathComponent()
        .appendingPathComponent("overnight-bridge")

    private final class BundleMarker {}

    /// Runs the bridge on its own threads (never on the async pool).
    static func runBridge(stdin: String, arguments: [String] = [],
                          environment: [String: String]) async throws -> Result {
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.environment = environment
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        let start = ContinuousClock.now
        try process.run()
        return await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                // Feed stdin on another thread: big inputs would otherwise fill the pipe and stall.
                Thread.detachNewThread {
                    try? input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
                    try? input.fileHandleForWriting.close()
                }
                let out = output.fileHandleForReading.readDataToEndOfFile()
                let err = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: Result(
                    stdout: String(decoding: out, as: UTF8.self),
                    stderr: String(decoding: err, as: UTF8.self),
                    exitCode: process.terminationStatus,
                    elapsed: ContinuousClock.now - start))
            }
        }
    }

    private let preToolUse = #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"npm test"}}"#

    // MARK: - Tests

    @Test("The binary was built")
    func binaryExists() {
        #expect(FileManager.default.isExecutableFile(atPath: Self.binary.path))
    }

    @Test("App not running → prints nothing, exits 0, fast")
    func appNotRunning() async throws {
        let dir = try UnixSocketTests.TempDir(); defer { dir.cleanup() }
        let r = try await Self.runBridge(stdin: preToolUse, environment: ["OVERNIGHT_SOCKET": dir.socketPath])
        #expect(r.exitCode == 0)
        #expect(r.stdout.isEmpty)
        #expect(r.stderr.isEmpty)
        #expect(r.elapsed < .seconds(1))
    }

    @Test("App denies → Claude Code gets a deny decision")
    func appDenies() async throws {
        let dir = try UnixSocketTests.TempDir(); defer { dir.cleanup() }
        let server = UnixSocketServer(path: dir.socketPath) { request in
            BridgeResponse(id: request.id, decision: .deny, reason: "Denied from phone")
        }
        try server.start(); defer { server.stop() }

        let r = try await Self.runBridge(stdin: preToolUse, environment: ["OVERNIGHT_SOCKET": dir.socketPath])

        #expect(r.exitCode == 0)
        let json = try #require(JSONSerialization.jsonObject(with: Data(r.stdout.utf8)) as? [String: Any])
        let inner = try #require(json["hookSpecificOutput"] as? [String: Any])
        #expect(inner["permissionDecision"] as? String == "deny")
        #expect(inner["permissionDecisionReason"] as? String == "Denied from phone")
    }

    @Test("Codex: the installed hook command runs through the shell, tags the event, and returns an allow")
    func codexHook() async throws {
        let dir = try UnixSocketTests.TempDir(); defer { dir.cleanup() }
        let received = Locked<[String]>([])
        let server = UnixSocketServer(path: dir.socketPath) { request in
            received.update { $0.append(request.payload) }
            return BridgeResponse(id: request.id, decision: .allow)
        }
        try server.start(); defer { server.stop() }

        let file = try HookInstaller.install(into: nil, bridgePath: Self.binary.path, target: .codex)
        let root = try #require(try JSONSerialization.jsonObject(with: file) as? [String: Any])
        let group = try #require(((root["hooks"] as? [String: Any])?["PermissionRequest"] as? [[String: Any]])?.first)
        let command = try #require((group["hooks"] as? [[String: Any]])?.first?["command"] as? String)

        let ask = #"{"session_id":"c1","hook_event_name":"PermissionRequest","cwd":"/a/app","tool_name":"Bash","tool_input":{"command":"ls"},"turn_id":"t1"}"#
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", command]
        process.environment = ["OVERNIGHT_SOCKET": dir.socketPath, "PATH": "/usr/bin:/bin"]
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        input.fileHandleForWriting.write(Data(ask.utf8))
        try input.fileHandleForWriting.close()
        let out = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()

        #expect(process.terminationStatus == 0)
        #expect(out.contains(#""behavior":"allow""#))
        #expect(out.contains(#""hookEventName":"PermissionRequest""#))
        let payload = try #require(received.get().first)
        let event = try HookEvent.parse(Data(payload.utf8))
        #expect(event.agent == .codex)
        #expect(event.label == "Codex · app")
    }

    @Test("Lifecycle events reach the app, and print nothing")
    func lifecycleEvent() async throws {
        let dir = try UnixSocketTests.TempDir(); defer { dir.cleanup() }
        let received = Locked<[String]>([])
        let server = UnixSocketServer(path: dir.socketPath) { request in
            received.update { $0.append(request.payload) }
            return BridgeResponse(id: request.id, decision: .allow)   // ignored for Stop
        }
        try server.start(); defer { server.stop() }

        let stop = #"{"session_id":"s1","hook_event_name":"Stop"}"#
        let r = try await Self.runBridge(stdin: stop, environment: ["OVERNIGHT_SOCKET": dir.socketPath])

        #expect(r.exitCode == 0)
        #expect(r.stdout.isEmpty)
        #expect(received.get() == [stop])
    }

    @Test("Bad input: exit 0, no output, app never contacted", arguments: ["", "garbage", "[]"])
    func badInput(stdin: String) async throws {
        let dir = try UnixSocketTests.TempDir(); defer { dir.cleanup() }
        let contacted = Locked(0)
        let server = UnixSocketServer(path: dir.socketPath) { request in
            contacted.update { $0 += 1 }
            return BridgeResponse(id: request.id, decision: .deny)
        }
        try server.start(); defer { server.stop() }

        let r = try await Self.runBridge(stdin: stdin, environment: ["OVERNIGHT_SOCKET": dir.socketPath])

        #expect(r.exitCode == 0)
        #expect(r.stdout.isEmpty)
        #expect(r.stderr.isEmpty)
        #expect(contacted.get() == 0)
    }

    @Test("Slow app → gives up at --timeout and passes through")
    func slowApp() async throws {
        let dir = try UnixSocketTests.TempDir(); defer { dir.cleanup() }
        let server = UnixSocketServer(path: dir.socketPath) { request in
            try? await Task.sleep(for: .seconds(5))
            return BridgeResponse(id: request.id, decision: .allow)
        }
        try server.start(); defer { server.stop() }

        let r = try await Self.runBridge(stdin: preToolUse, arguments: ["--timeout", "0.3"],
                                         environment: ["OVERNIGHT_SOCKET": dir.socketPath])

        #expect(r.exitCode == 0)
        #expect(r.stdout.isEmpty)
        #expect(r.elapsed < .seconds(2))
    }

    @Test("A 2 MB tool output is shrunk, and the event still arrives")
    func hugePayload() async throws {
        let dir = try UnixSocketTests.TempDir(); defer { dir.cleanup() }
        let received = Locked<String?>(nil)
        let server = UnixSocketServer(path: dir.socketPath) { request in
            received.set(request.payload)
            return BridgeResponse(id: request.id, decision: .none)
        }
        try server.start(); defer { server.stop() }

        let huge = String(repeating: "x", count: 2_000_000)
        let stdin = #"{"session_id":"big","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"cat log"},"tool_response":{"stdout":"\#(huge)"}}"#
        let r = try await Self.runBridge(stdin: stdin, environment: ["OVERNIGHT_SOCKET": dir.socketPath])

        #expect(r.exitCode == 0)
        let payload = try #require(received.get())
        let event = try HookEvent.parse(Data(payload.utf8))
        #expect(event.sessionID == "big")
        #expect(event.command == "cat log")
        #expect(payload.utf8.count <= BridgeRunner.maxPayloadBytes)
    }

    @Test("--socket beats OVERNIGHT_SOCKET")
    func flagBeatsEnv() async throws {
        let dir = try UnixSocketTests.TempDir(); defer { dir.cleanup() }
        let server = UnixSocketServer(path: dir.socketPath) { request in
            BridgeResponse(id: request.id, decision: .ask)
        }
        try server.start(); defer { server.stop() }

        let r = try await Self.runBridge(stdin: preToolUse, arguments: ["--socket", dir.socketPath],
                                         environment: ["OVERNIGHT_SOCKET": dir.url.appendingPathComponent("dead.sock").path])
        #expect(r.stdout.contains(#""permissionDecision":"ask""#))
    }

    @Test("With no flag or env, uses ~/Library/Application Support/Overnight/bridge.sock")
    func defaultSocketUnderHome() async throws {
        // Short base path: real Unix socket paths are limited to 103 bytes.
        let home = URL(fileURLWithPath: "/tmp").appendingPathComponent("llh-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: home) }
        let socket = BridgeConfig.defaultSocketPath(homeDirectory: home.path)
        try FileManager.default.createDirectory(atPath: (socket as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        let server = UnixSocketServer(path: socket) { request in
            BridgeResponse(id: request.id, decision: .deny)
        }
        try server.start(); defer { server.stop() }

        let r = try await Self.runBridge(stdin: preToolUse, environment: ["HOME": home.path])
        #expect(r.stdout.contains(#""permissionDecision":"deny""#))
    }
}
