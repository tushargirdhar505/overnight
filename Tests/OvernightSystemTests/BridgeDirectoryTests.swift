import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

@Suite("Bridge socket folder")
struct BridgeDirectoryTests {

    final class Temp {
        let url = URL(fileURLWithPath: "/tmp").appendingPathComponent("lld-\(UUID().uuidString.prefix(6))")
        init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        deinit { try? FileManager.default.removeItem(at: url) }
        func path(_ name: String) -> String { url.appendingPathComponent(name).path }
    }

    private func mode(_ path: String) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
    }

    @Test("Creates the folder private to you (0700)")
    func creates() throws {
        let tmp = try Temp()
        let dir = tmp.path("a/Overnight")
        try BridgeDirectory.prepare(dir)
        #expect(try mode(dir) == 0o700)
    }

    @Test("Tightens an existing folder that's too open")
    func tightens() throws {
        let tmp = try Temp()
        let dir = tmp.path("Overnight")
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o755])
        try BridgeDirectory.prepare(dir)
        #expect(try mode(dir) == 0o700)
    }

    @Test("Refuses a symlink (someone could point it elsewhere)")
    func refusesSymlink() throws {
        let tmp = try Temp()
        try FileManager.default.createDirectory(atPath: tmp.path("real"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: tmp.path("Overnight"), withDestinationPath: tmp.path("real"))
        #expect(throws: BridgeDirectory.Error.notAPrivateDirectory) { try BridgeDirectory.prepare(tmp.path("Overnight")) }
    }

    @Test("Refuses a regular file in the way")
    func refusesFile() throws {
        let tmp = try Temp()
        FileManager.default.createFile(atPath: tmp.path("Overnight"), contents: Data())
        #expect(throws: BridgeDirectory.Error.notAPrivateDirectory) { try BridgeDirectory.prepare(tmp.path("Overnight")) }
    }

    @Test("Socket path is the bridge's default")
    func socketPath() {
        #expect(BridgeDirectory.socketPath(homeDirectory: "/Users/me") == BridgeConfig.defaultSocketPath(homeDirectory: "/Users/me"))
        #expect(BridgeDirectory.directory(homeDirectory: "/Users/me") == "/Users/me/Library/Application Support/Overnight")
    }
}

@Suite("Integration: real overnight-bridge → app socket → engine → helper")
struct BridgeToEngineTests {

    static let bridge = Bundle(for: Marker.self).bundleURL.deletingLastPathComponent().appendingPathComponent("overnight-bridge")
    private final class Marker {}

    private func runBridge(_ stdin: String, socket: String) async throws -> Int32 {
        try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                do {
                    let p = Process()
                    p.executableURL = Self.bridge
                    p.environment = ["OVERNIGHT_SOCKET": socket]
                    let input = Pipe()
                    p.standardInput = input
                    p.standardOutput = FileHandle.nullDevice
                    try p.run()
                    input.fileHandleForWriting.write(Data(stdin.utf8))
                    try input.fileHandleForWriting.close()
                    p.waitUntilExit()
                    continuation.resume(returning: p.terminationStatus)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    @Test("A prompt in Claude Code keeps the Mac awake; Stop lets it sleep")
    func endToEnd() async throws {
        let home = URL(fileURLWithPath: "/tmp").appendingPathComponent("llh-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: home) }
        try BridgeDirectory.prepare(BridgeDirectory.directory(homeDirectory: home.path))
        let socket = BridgeDirectory.socketPath(homeDirectory: home.path)

        let helper = FakeMessenger()
        let world = helper.world
        let engine = AppEngine(helper: helper, now: { world.now },
                               read: { Readings(battery: nil, thermal: .nominal, lidClosed: false, online: true) })
        let server = UnixSocketServer(path: socket) { await engine.handle($0) }
        try server.start(); defer { server.stop() }

        #expect(try await runBridge(#"{"session_id":"s1","hook_event_name":"UserPromptSubmit","cwd":"/x"}"#, socket: socket) == 0)
        #expect(helper.control.calls.last == true)
        #expect(await engine.snapshot.sessions.map(\.id) == ["s1"])

        #expect(try await runBridge(#"{"session_id":"s1","hook_event_name":"Stop"}"#, socket: socket) == 0)
        #expect(helper.control.calls.last == false)
    }
}
