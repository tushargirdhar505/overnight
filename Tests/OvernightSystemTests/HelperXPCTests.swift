import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

@Suite("Code-signing requirements")
struct RequirementTests {

    @Test("Production requirement pins identifier, Apple-issued cert and team")
    func production() throws {
        #expect(try CodeRequirement.make(identifier: "tech.tushargirdhar.overnight", teamID: "AB12CD34EF")
                == #"identifier "tech.tushargirdhar.overnight" and anchor apple generic and certificate leaf[subject.OU] = "AB12CD34EF""#)
    }

    @Test("Identifier-only requirement (tests, unsigned dev builds)")
    func identifierOnly() throws {
        #expect(try CodeRequirement.make(identifier: "com.apple.xctest", teamID: nil) == #"identifier "com.apple.xctest""#)
    }

    @Test("Values that could inject requirement syntax are refused",
          arguments: [("x\" or anchor apple", "AB12CD34EF"), ("", "AB12CD34EF"), ("tech.tushargirdhar.overnight", "AB\" or true"),
                      ("tech.tushargirdhar.overnight", ""), ("dev overnight", nil)] as [(String, String?)])
    func refusesInjection(identifier: String, teamID: String?) {
        #expect(throws: CodeRequirement.InvalidValue.self) { try CodeRequirement.make(identifier: identifier, teamID: teamID) }
    }

    @Test("Can read this process's own signing identifier")
    func ownIdentity() throws {
        let identity = try #require(CodeSigningIdentity.current())
        #expect(!identity.identifier.isEmpty)
    }
}

@Suite("Integration: helper XPC (real NSXPC, anonymous listener, no root)")
struct HelperXPCTests {

    /// A real HelperService (fake pmset) behind a real XPC listener.
    final class Rig: @unchecked Sendable {
        let control = FakeSleepControl()
        let world = FakeWorld()
        let listener = NSXPCListener.anonymous()
        let server: HelperXPCServer
        let handled = Locked(0)

        init(clientRequirement: String, delay: Duration = .zero) {
            let world = self.world
            let service = HelperService(control: control, now: { world.now }, safety: { world.safety })
            service.start()
            let handled = self.handled
            server = HelperXPCServer(listener: listener, clientRequirement: clientRequirement) { data in
                handled.update { $0 += 1 }
                if delay > .zero { Thread.sleep(forTimeInterval: Double(delay.components.seconds) + Double(delay.components.attoseconds) / 1e18) }
                return service.handle(data)
            }
            server.resume()
        }

        func client(serverRequirement: String, onDisconnect: @escaping @Sendable () -> Void = {}) -> HelperXPCClient {
            let endpoint = listener.endpoint
            return HelperXPCClient(serverRequirement: serverRequirement, onDisconnect: onDisconnect) {
                NSXPCConnection(listenerEndpoint: endpoint)
            }
        }

        deinit { listener.invalidate() }
    }

    /// Both ends are this test process, so "self" satisfies both requirements.
    static let me: String = {
        let id = CodeSigningIdentity.current()!.identifier
        return try! CodeRequirement.make(identifier: id, teamID: nil)
    }()
    static let notMe = try! CodeRequirement.make(identifier: "tech.tushargirdhar.overnight", teamID: "AB12CD34EF")

    @Test("keepAwake goes through XPC to the helper and the real reply comes back")
    func roundTrip() async throws {
        let rig = Rig(clientRequirement: Self.me)
        let client = rig.client(serverRequirement: Self.me)
        let reply = try await client.send(.keepAwake(leaseSeconds: 90), timeout: .seconds(5)).get()
        #expect(reply.sleepDisabled)
        #expect(reply.leaseRemainingSeconds == 90)
        #expect(rig.control.calls == [false, true])
    }

    @Test("Helper rejects a caller that isn't our signed app: nothing is handled")
    func helperRejectsStranger() async throws {
        let rig = Rig(clientRequirement: Self.notMe)
        let client = rig.client(serverRequirement: Self.me)
        let result = await client.send(.keepAwake(leaseSeconds: 90), timeout: .seconds(5))
        #expect(result.failure != nil)
        #expect(rig.handled.get() == 0)
        #expect(rig.control.calls == [false])
    }

    @Test("App rejects a helper that isn't our signed helper")
    func appRejectsImpostor() async throws {
        let rig = Rig(clientRequirement: Self.me)
        let client = rig.client(serverRequirement: Self.notMe)
        let result = await client.send(.status, timeout: .seconds(5))
        #expect(result.failure != nil)
    }

    @Test("A helper that doesn't answer in time → timedOut, fast")
    func timeout() async throws {
        let rig = Rig(clientRequirement: Self.me, delay: .seconds(3))
        let client = rig.client(serverRequirement: Self.me)
        let start = ContinuousClock.now
        let result = await client.send(.status, timeout: .milliseconds(300))
        #expect(result.failure == .timedOut)
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test("Helper goes away → the app is told (so it re-sends its lease)")
    func disconnect() async throws {
        let rig = Rig(clientRequirement: Self.me)
        let told = Locked(0)
        let client = rig.client(serverRequirement: Self.me, onDisconnect: { told.update { $0 += 1 } })
        _ = try await client.send(.status, timeout: .seconds(5)).get()

        rig.server.invalidateConnections()
        for _ in 0..<50 where told.get() == 0 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(told.get() >= 1)
    }

    @Test("After a disconnect the client reconnects on the next send")
    func reconnects() async throws {
        let rig = Rig(clientRequirement: Self.me)
        let client = rig.client(serverRequirement: Self.me)
        _ = try await client.send(.status, timeout: .seconds(5)).get()
        rig.server.invalidateConnections()
        try await Task.sleep(for: .milliseconds(100))
        let reply = try await client.send(.keepAwake(leaseSeconds: 60), timeout: .seconds(5)).get()
        #expect(reply.sleepDisabled)
    }

    @Test("Many concurrent sends all get answers")
    func concurrent() async throws {
        let rig = Rig(clientRequirement: Self.me)
        let client = rig.client(serverRequirement: Self.me)
        let ok = await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<50 { group.addTask { (try? await client.send(.status, timeout: .seconds(5)).get()) != nil } }
            return await group.reduce(0) { $0 + ($1 ? 1 : 0) }
        }
        #expect(ok == 50)
    }
}

extension Result {
    var failure: Failure? { if case .failure(let e) = self { e } else { nil } }
}
