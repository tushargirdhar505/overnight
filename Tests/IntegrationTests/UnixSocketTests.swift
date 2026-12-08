import Foundation
import Testing
@testable import LidlessCore

/// Real Unix domain sockets. Every test gets its own temporary folder,
/// so tests can run in parallel without touching each other or the real app.
@Suite("Integration: Unix socket bridge")
struct UnixSocketTests {

    // MARK: - Helpers

    /// A private temp folder; the socket lives inside it. Removed by `cleanup()`.
    struct TempDir {
        let url: URL
        init() throws {
            url = FileManager.default.temporaryDirectory
                .appendingPathComponent("ll-\(UUID().uuidString.prefix(8))")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        var socketPath: String { url.appendingPathComponent("b.sock").path }
        func cleanup() { try? FileManager.default.removeItem(at: url) }
    }

    /// A server that answers every request with `decision`, echoing the request ID.
    private func answering(_ decision: BridgeDecision, at path: String,
                           delay: Duration = .zero) -> UnixSocketServer {
        UnixSocketServer(path: path) { request in
            if delay > .zero { try? await Task.sleep(for: delay) }
            return BridgeResponse(id: request.id, decision: decision, reason: "test")
        }
    }

    private let payload = #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash"}"#

    // MARK: - Happy path

    @Test("Round trip: the client gets the app's decision")
    func roundTrip() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let server = answering(.deny, at: dir.socketPath)
        try server.start(); defer { server.stop() }

        let outcome = await sendOffPool(payload: payload, to: dir.socketPath, timeout: .seconds(2))

        guard case .response(let response) = outcome else {
            Issue.record("Expected a response, got \(outcome)"); return
        }
        #expect(response.decision == .deny)
        #expect(response.reason == "test")
    }

    @Test("The app receives the exact payload the bridge sent")
    func payloadArrivesIntact() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let received = Locked<String?>(nil)
        let server = UnixSocketServer(path: dir.socketPath) { request in
            received.set(request.payload)
            return BridgeResponse(id: request.id, decision: .none)
        }
        try server.start(); defer { server.stop() }

        let tricky = #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_input":{"command":"echo \"hi\"\nls ✓"}}"#
        _ = await sendOffPool(payload: tricky, to: dir.socketPath, timeout: .seconds(2))

        #expect(received.get() == tricky)
    }

    @Test("Many clients at once each get their own answer")
    func concurrentClients() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let server = UnixSocketServer(path: dir.socketPath) { request in
            // Echo the payload back as the reason so each client can check it got *its* answer.
            BridgeResponse(id: request.id, decision: .allow, reason: request.payload)
        }
        try server.start(); defer { server.stop() }

        let path = dir.socketPath
        let mismatches = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<20 {
                group.addTask {
                    let outcome = await sendOffPool(payload: "client-\(i)", to: path, timeout: .seconds(5))
                    if case .response(let r) = outcome, r.reason == "client-\(i)" { return true }
                    return false
                }
            }
            var bad = 0
            for await ok in group where !ok { bad += 1 }
            return bad
        }
        #expect(mismatches == 0)
    }

    // MARK: - Fail-safe paths

    @Test("No socket file at all → appUnavailable, quickly")
    func noServer() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let start = ContinuousClock.now
        let outcome = await sendOffPool(payload: payload, to: dir.socketPath, timeout: .seconds(5))
        #expect(outcome == .appUnavailable)
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    @Test("App too slow → timedOut, without waiting for the app")
    func slowServer() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let server = answering(.allow, at: dir.socketPath, delay: .seconds(3))
        try server.start(); defer { server.stop() }

        let start = ContinuousClock.now
        let outcome = await sendOffPool(payload: payload, to: dir.socketPath, timeout: .milliseconds(300))

        #expect(outcome == .timedOut)
        #expect(ContinuousClock.now - start < .milliseconds(1500))
    }

    @Test("App answers garbage → protocolError")
    func garbageResponse() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let server = UnixSocketServer(path: dir.socketPath, rawHandler: { _ in Data("lol\n".utf8) })
        try server.start(); defer { server.stop() }

        #expect(await sendOffPool(payload: payload, to: dir.socketPath, timeout: .seconds(2)) == .protocolError)
    }

    @Test("App answers with someone else's request ID → protocolError")
    func wrongID() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let server = UnixSocketServer(path: dir.socketPath) { _ in
            BridgeResponse(id: "not-yours", decision: .allow)
        }
        try server.start(); defer { server.stop() }

        #expect(await sendOffPool(payload: payload, to: dir.socketPath, timeout: .seconds(2)) == .protocolError)
    }

    @Test("App hangs up without answering → protocolError")
    func hangUp() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let server = UnixSocketServer(path: dir.socketPath, rawHandler: { _ in nil })
        try server.start(); defer { server.stop() }

        #expect(await sendOffPool(payload: payload, to: dir.socketPath, timeout: .seconds(2)) == .protocolError)
    }

    @Test("After stop(), the socket file is gone and clients see appUnavailable")
    func stopCleansUp() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let server = answering(.allow, at: dir.socketPath)
        try server.start()
        server.stop()

        #expect(!FileManager.default.fileExists(atPath: dir.socketPath))
        #expect(await sendOffPool(payload: payload, to: dir.socketPath, timeout: .seconds(1)) == .appUnavailable)
    }

    // MARK: - Safety of the socket file

    @Test("The socket file is private to the current user (mode 0600)")
    func permissions() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let server = answering(.none, at: dir.socketPath)
        try server.start(); defer { server.stop() }

        let attrs = try FileManager.default.attributesOfItem(atPath: dir.socketPath)
        let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(mode == 0o600)
    }

    @Test("A leftover socket from a crashed app is replaced")
    func staleSocketReplaced() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let crashed = answering(.deny, at: dir.socketPath)
        try crashed.start()
        crashed.abandonForTesting()           // closes the listener but leaves the file, like a crash
        #expect(FileManager.default.fileExists(atPath: dir.socketPath))

        let fresh = answering(.ask, at: dir.socketPath)
        try fresh.start(); defer { fresh.stop() }

        guard case .response(let r) = await sendOffPool(payload: payload, to: dir.socketPath, timeout: .seconds(2)) else {
            Issue.record("Expected a response"); return
        }
        #expect(r.decision == .ask)
    }

    @Test("After a crash, a new server always starts, even while programs are being launched")
    func restartWhileSpawning() async throws {
        // Launching a program briefly gives the new process a copy of our descriptors
        // (gone within ~5 ms). A crashed server's socket can look alive during that window.
        let stop = Locked(false)
        let spawner = Thread {
            while !stop.get() {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/true")
                try? p.run()
                p.waitUntilExit()
            }
        }
        spawner.start()
        defer { stop.set(true) }

        var failures = 0
        for _ in 0..<100 {
            let dir = try TempDir(); defer { dir.cleanup() }
            let crashed = answering(.none, at: dir.socketPath)
            try crashed.start()
            crashed.abandonForTesting()
            let fresh = answering(.none, at: dir.socketPath)
            do { try fresh.start(); fresh.stop() } catch { failures += 1 }
        }
        #expect(failures == 0, "\(failures) of 100 restarts failed")
    }

    @Test("Sockets are close-on-exec and never raise SIGPIPE")
    func socketFlags() throws {
        let fd = try Socket.make(); defer { close(fd) }
        #expect(fcntl(fd, F_GETFD) & FD_CLOEXEC != 0)
        var on: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, &len)
        #expect(on != 0)
    }

    @Test("Refuses to start if the path is a regular file, and leaves that file alone")
    func refusesToDeleteRegularFile() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        try Data("important".utf8).write(to: URL(fileURLWithPath: dir.socketPath))

        let server = answering(.none, at: dir.socketPath)
        #expect(throws: UnixSocketError.pathOccupiedByNonSocket) { try server.start() }
        #expect(try String(contentsOfFile: dir.socketPath, encoding: .utf8) == "important")
    }

    @Test("A second server cannot take over a live socket")
    func addressInUse() async throws {
        let dir = try TempDir(); defer { dir.cleanup() }
        let first = answering(.deny, at: dir.socketPath)
        try first.start(); defer { first.stop() }

        let second = answering(.allow, at: dir.socketPath)
        #expect(throws: UnixSocketError.addressInUse) { try second.start() }

        guard case .response(let r) = await sendOffPool(payload: payload, to: dir.socketPath, timeout: .seconds(2)) else {
            Issue.record("Expected a response"); return
        }
        #expect(r.decision == .deny)
    }

    @Test("Paths longer than the OS limit are rejected clearly")
    func pathTooLong() async {
        let path = "/tmp/" + String(repeating: "a", count: 200) + ".sock"
        let server = answering(.none, at: path)
        #expect(throws: UnixSocketError.pathTooLong) { try server.start() }
        #expect(await sendOffPool(payload: payload, to: path, timeout: .seconds(1)) == .appUnavailable)
    }
}

/// `BridgeClient.send` blocks (that's fine in the short-lived bridge process).
/// In async tests, run it on its own thread so it never ties up Swift's shared
/// cooperative thread pool, which the server's handler Tasks also need.
func sendOffPool(payload: String, to path: String, timeout: Duration) async -> BridgeOutcome {
    await withCheckedContinuation { continuation in
        Thread.detachNewThread {
            continuation.resume(returning: BridgeClient.send(payload: payload, to: path, timeout: timeout))
        }
    }
}

/// Tiny thread-safe box for test bookkeeping.
final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    init(_ value: Value) { self.value = value }
    func get() -> Value { lock.withLock { value } }
    func set(_ new: Value) { lock.withLock { value = new } }
    func update(_ body: (inout Value) -> Void) { lock.withLock { body(&value) } }
}
