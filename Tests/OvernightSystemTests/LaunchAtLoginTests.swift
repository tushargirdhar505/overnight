import Foundation
import Testing
@testable import OvernightSystem

/// A pretend login item.
final class FakeLoginItem: LoginItemControlling, @unchecked Sendable {
    var status: HelperInstallStatus = .notRegistered
    var failNext: Error?
    var calls: [String] = []

    func register() throws {
        calls.append("register")
        if let e = failNext { failNext = nil; throw e }
        status = .enabled
    }
    func unregister() throws {
        calls.append("unregister")
        if let e = failNext { failNext = nil; throw e }
        status = .notRegistered
    }
    func openSettings() { calls.append("settings") }
}

struct Boom: Error {}

@Suite("Launch at login")
struct LaunchAtLoginTests {
    @Test("macOS status maps to what the switch shows", arguments: [
        (HelperInstallStatus.enabled, LaunchAtLogin.State.on),
        (.notRegistered, .off),
        (.requiresApproval, .needsApproval),
        (.notFound, .unavailable),
    ])
    func states(status: HelperInstallStatus, state: LaunchAtLogin.State) {
        let item = FakeLoginItem(); item.status = status
        #expect(LaunchAtLogin(item: item).state == state)
        #expect(LaunchAtLogin(item: item).isOn == (state == .on || state == .needsApproval))
    }

    @Test("Turning on registers, turning off unregisters")
    func toggle() {
        let item = FakeLoginItem()
        let login = LaunchAtLogin(item: item)
        #expect(login.set(true) == .success(.on))
        #expect(login.set(false) == .success(.off))
        #expect(item.calls == ["register", "unregister"])
    }

    @Test("Asking for what's already the case does nothing")
    func noChange() {
        let item = FakeLoginItem()
        let login = LaunchAtLogin(item: item)
        #expect(login.set(false) == .success(.off))
        item.status = .enabled
        #expect(login.set(true) == .success(.on))
        #expect(item.calls.isEmpty)
    }

    @Test("A failure is reported and the state is what macOS says")
    func failure() {
        let item = FakeLoginItem(); item.failNext = Boom()
        let login = LaunchAtLogin(item: item)
        #expect(login.set(true) == .failure(.couldNotChange))
        #expect(login.state == .off)
        #expect(!LaunchAtLogin.Failure.couldNotChange.message.isEmpty)
    }

    @Test("Needing approval opens Login Items in System Settings")
    func approval() {
        let item = FakeLoginItem()
        item.status = .requiresApproval
        let login = LaunchAtLogin(item: item)
        #expect(login.set(true) == .success(.needsApproval))
        #expect(item.calls == ["settings"])
    }

    @Test("Every state has a short explanation (empty when on or off)")
    func notes() {
        #expect(LaunchAtLogin.State.on.note == nil)
        #expect(LaunchAtLogin.State.off.note == nil)
        #expect(LaunchAtLogin.State.needsApproval.note?.contains("Login Items") == true)
        #expect(LaunchAtLogin.State.unavailable.note?.isEmpty == false)
    }
}
