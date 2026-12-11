import Foundation
import Testing
@testable import OvernightCore
import OvernightTestSupport

/// The real `overnight` binary installs the real `overnight-bridge` into a settings file,
/// and the command it wrote actually works when run the way Claude Code runs hooks.
@Suite("Integration: hook install")
struct HookInstallTests {

    static let products = BridgeBinaryTests.binary.deletingLastPathComponent()
    static let overnight = products.appendingPathComponent("overnight")

    final class Sandbox {
        let url: URL
        let settings: String
        /// A copy of the real bridge in a folder with a space, like "Application Support".
        let bridge: String
        init() throws {
            let fm = FileManager.default
            url = fm.temporaryDirectory.appendingPathComponent("lli-\(UUID().uuidString)")
            let bridgeDir = url.appendingPathComponent("Application Support/Overnight")
            try fm.createDirectory(at: bridgeDir, withIntermediateDirectories: true)
            bridge = bridgeDir.appendingPathComponent("overnight-bridge").path
            try fm.copyItem(atPath: BridgeBinaryTests.binary.path, toPath: bridge)
            settings = url.appendingPathComponent(".claude/settings.json").path
        }
        deinit { try? FileManager.default.removeItem(at: url) }
    }

    /// Runs a program to completion off the async pool.
    static func run(_ executable: String, _ arguments: [String], stdin: String = "",
                    environment: [String: String] = [:]) async throws -> (out: String, err: String, code: Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        return await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                try? input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
                try? input.fileHandleForWriting.close()
                let out = output.fileHandleForReading.readDataToEndOfFile()
                let err = errors.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: (String(decoding: out, as: UTF8.self),
                                                String(decoding: err, as: UTF8.self),
                                                process.terminationStatus))
            }
        }
    }

    private func hookCommand(_ settings: String, _ event: String) throws -> String {
        let json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: settings)))
                                as? [String: Any])
        let groups = try #require((json["hooks"] as? [String: Any])?[event] as? [[String: Any]])
        let hook = try #require((groups.first?["hooks"] as? [[String: Any]])?.first)
        return try #require(hook["command"] as? String)
    }

    @Test("The overnight binary was built")
    func binaryExists() {
        #expect(FileManager.default.isExecutableFile(atPath: Self.overnight.path))
    }

    @Test("Installed PreToolUse command runs the bridge through the shell and reaches the app")
    func installedCommandWorks() async throws {
        let box = try Sandbox()
        let install = try await Self.run(Self.overnight.path,
                                         ["hooks", "install", "--bridge", box.bridge, "--settings", box.settings])
        #expect(install.code == 0, "\(install.err)")

        let command = try hookCommand(box.settings, "PreToolUse")
        #expect(command.contains(" "))   // the space is in there, so quoting matters

        let dir = try UnixSocketTests.TempDir(); defer { dir.cleanup() }
        let server = UnixSocketServer(path: dir.socketPath) { request in
            BridgeResponse(id: request.id, decision: .deny, reason: "via shell")
        }
        try server.start(); defer { server.stop() }

        let event = #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"ls"}}"#
        let r = try await Self.run("/bin/sh", ["-c", command], stdin: event,
                                   environment: ["OVERNIGHT_SOCKET": dir.socketPath])
        #expect(r.code == 0)
        #expect(r.out.contains(#""permissionDecision":"deny""#))
        #expect(r.out.contains("via shell"))
    }

    @Test("Default bridge is the one next to overnight; status and uninstall round-trip")
    func defaultsAndRoundTrip() async throws {
        let box = try Sandbox()
        try FileManager.default.createDirectory(atPath: (box.settings as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try #"{"model":"opus"}"#.write(toFile: box.settings, atomically: true, encoding: .utf8)
        let env = ["HOME": box.url.path]

        let install = try await Self.run(Self.overnight.path, ["hooks", "install"], environment: env)
        #expect(install.code == 0, "\(install.err)")
        let expected = try HookInstaller.command(forBridge: BridgeBinaryTests.binary.path)
        #expect(try hookCommand(box.settings, "Stop") == expected)

        let status = try await Self.run(Self.overnight.path, ["hooks", "status"], environment: env)
        #expect(status.out.hasPrefix("Installed"))

        let uninstall = try await Self.run(Self.overnight.path, ["hooks", "uninstall"], environment: env)
        #expect(uninstall.code == 0)
        let after = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: box.settings)))
                                 as? [String: Any])
        #expect(NSDictionary(dictionary: after) == ["model": "opus"])
    }

    @Test("Broken settings: exit 1, message on stderr, file untouched")
    func brokenSettings() async throws {
        let box = try Sandbox()
        try FileManager.default.createDirectory(atPath: (box.settings as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try "{oops".write(toFile: box.settings, atomically: true, encoding: .utf8)

        let r = try await Self.run(Self.overnight.path,
                                   ["hooks", "install", "--bridge", box.bridge, "--settings", box.settings])
        #expect(r.code == 1)
        #expect(r.err.contains("not valid JSON"))
        #expect(try String(contentsOfFile: box.settings, encoding: .utf8) == "{oops")
    }
}
