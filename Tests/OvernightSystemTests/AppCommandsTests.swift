import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

final class FakeInstaller: HelperInstalling, @unchecked Sendable {
    let state: Locked<HelperInstallStatus>
    let registerError: Locked<Error?> = Locked(nil)
    /// What status becomes after register() (e.g. requiresApproval).
    let afterRegister: Locked<HelperInstallStatus>
    let openedSettings = Locked(0)
    let calls = Locked<[String]>([])

    init(_ status: HelperInstallStatus, afterRegister: HelperInstallStatus = .enabled) {
        state = Locked(status)
        self.afterRegister = Locked(afterRegister)
    }
    var status: HelperInstallStatus { state.get() }
    func register() throws {
        calls.update { $0.append("register") }
        state.set(afterRegister.get())
        if let error = registerError.get() { throw error }
    }
    func unregister() throws {
        calls.update { $0.append("unregister") }
        state.set(.notRegistered)
    }
    func openApprovalSettings() { openedSettings.update { $0 += 1 } }
}

/// Answers like a real helper would, via a real HelperService (fake pmset).
final class FakeMessenger: HelperMessaging, @unchecked Sendable {
    let world = FakeWorld()
    let control = FakeSleepControl()
    let sent = Locked<[HelperRequest]>([])
    let down = Locked(false)
    let service: HelperService

    init() {
        let world = self.world
        service = HelperService(control: control, now: { world.now }, safety: { world.safety })
        service.start()
    }
    func send(_ request: HelperRequest, timeout: Duration) async -> Result<HelperReply, HelperClientError> {
        sent.update { $0.append(request) }
        if down.get() { return .failure(.connectionFailed) }
        let reply = service.handle(try! HelperMessages.encode(request))
        return .success(try! HelperMessages.decodeReply(reply))
    }
}

@Suite("App commands")
struct AppCommandsTests {

    final class Run: @unchecked Sendable {
        let installer: FakeInstaller
        let helper = FakeMessenger()
        let lines = Locked<[String]>([])
        init(_ installer: FakeInstaller = FakeInstaller(.enabled)) { self.installer = installer }

        func callAsFunction(_ args: String...) async -> Int32 {
            let world = helper.world
            let commands = AppCommands(installer: installer, helper: helper,
                                       sleep: { world.advance($0); self.helper.service.tick() },
                                       now: { world.now },
                                       print: { line in self.lines.update { $0.append(line) } })
            return await commands.run(args)
        }
        var output: String { lines.get().joined(separator: "\n") }
    }

    @Test("Which launches are terminal commands (everything else starts the menu bar app)", arguments: [
        ([String](), false), (["helper", "status"], true), (["status"], true), (["keep-awake", "5"], true),
        (["allow-sleep"], true), (["--help"], true), (["help"], true),
        (["-NSDocumentRevisionsDebugMode", "YES"], false), (["-psn_0_12345"], false),
    ])
    func isCommand(args: [String], expected: Bool) {
        #expect(AppCommands.isCommand(args) == expected)
    }

    @Test("Usage on no arguments")
    func usage() async {
        let run = Run()
        #expect(await run() == 0)
        #expect(run.output.contains("helper install"))
    }

    @Test("Unknown command → exit 2")
    func unknown() async {
        let run = Run()
        #expect(await run("dance") == 2)
    }

    @Test("helper status reports each state", arguments: [
        (HelperInstallStatus.enabled, "installed and enabled"),
        (.notRegistered, "not installed"),
        (.requiresApproval, "waiting for your approval"),
        (.notFound, "not installed"),   // macOS says notFound until first registered
    ])
    func helperStatus(status: HelperInstallStatus, text: String) async {
        let run = Run(FakeInstaller(status))
        #expect(await run("helper", "status") == 0)
        #expect(run.output.contains(text))
    }

    @Test("install when already enabled does nothing")
    func installAlready() async {
        let run = Run(FakeInstaller(.enabled))
        #expect(await run("helper", "install") == 0)
        #expect(run.installer.calls.get().isEmpty)
        #expect(run.output.contains("Already installed"))
    }

    @Test("install that needs approval opens System Settings and explains (register throws here on real macOS)")
    func installNeedsApproval() async {
        let installer = FakeInstaller(.notRegistered, afterRegister: .requiresApproval)
        installer.registerError.set(POSIXError(.EPERM))
        let run = Run(installer)
        #expect(await run("helper", "install") == 0)
        #expect(installer.openedSettings.get() == 1)
        #expect(run.output.contains("Login Items"))
    }

    @Test("install that succeeds")
    func installOK() async {
        let run = Run(FakeInstaller(.notRegistered, afterRegister: .enabled))
        #expect(await run("helper", "install") == 0)
        #expect(run.output.contains("Installed"))
    }

    @Test("install that really fails → exit 1 with the reason")
    func installFails() async {
        let installer = FakeInstaller(.notRegistered, afterRegister: .notFound)
        installer.registerError.set(POSIXError(.ENOENT))
        let run = Run(installer)
        #expect(await run("helper", "install") == 1)
        #expect(run.output.contains("Could not install"))
    }

    @Test("uninstall first lets the Mac sleep, then unregisters")
    func uninstall() async {
        let run = Run()
        _ = await run.helper.send(.keepAwake(leaseSeconds: 90), timeout: .seconds(1))   // lease still active
        #expect(run.helper.control.calls.last == true)
        #expect(await run("helper", "uninstall") == 0)
        #expect(run.helper.sent.get().last == .allowSleep)
        #expect(run.installer.calls.get() == ["unregister"])
        #expect(run.helper.control.calls.last == false)
    }

    @Test("status shows the helper's real state")
    func status() async {
        let run = Run()
        #expect(await run("status") == 0)
        #expect(run.output.contains("Sleep disabled: no"))
    }

    @Test("status when the helper can't be reached → exit 1, says what to do")
    func statusDown() async {
        let run = Run()
        run.helper.down.set(true)
        #expect(await run("status") == 1)
        #expect(run.output.contains("helper install"))
    }

    @Test("keep-awake renews every 30 s for the whole time, then lets the Mac sleep")
    func keepAwake() async {
        let run = Run()
        #expect(await run("keep-awake", "120") == 0)
        let sent = run.helper.sent.get()
        #expect(sent.filter { $0 == .keepAwake(leaseSeconds: 90) }.count == 4)   // t = 0, 30, 60, 90
        #expect(sent.last == .allowSleep)
        #expect(run.helper.control.calls == [false, true, false])               // never flapped
        #expect(run.output.contains("Sleep disabled: yes"))
    }

    @Test("Helper couldn't apply it (pmset failed) → app asks again at the next step, not in 30 s")
    func keepAwakeRetriesFailedApply() async {
        let run = Run()
        run.helper.control.failNext(1)
        #expect(await run("keep-awake", "20") == 0)
        #expect(run.helper.sent.get().filter { $0 == .keepAwake(leaseSeconds: 90) }.count == 2)
        #expect(run.output.contains("Sleep disabled: yes"))
    }

    @Test("keep-awake with a bad duration → exit 2", arguments: ["", "abc", "0", "-5", "100000"])
    func badDuration(value: String) async {
        let run = Run()
        #expect(await run("keep-awake", value) == 2)
        #expect(run.helper.sent.get().isEmpty)
    }

    @Test("keep-awake when the helper is down → exit 1, nothing pretends to work")
    func keepAwakeDown() async {
        let run = Run()
        run.helper.down.set(true)
        #expect(await run("keep-awake", "20") == 1)
        #expect(run.output.contains("Could not reach the helper"))
    }

    @Test("keep-awake reports a refusal (battery/heat) and stops")
    func keepAwakeRefused() async {
        let run = Run()
        run.helper.world.safety = HelperSafety(battery: BatteryStatus(percent: 3, onBattery: true), thermal: .nominal)
        #expect(await run("keep-awake", "60") == 1)
        #expect(run.output.contains("battery"))
    }

    @Test("allow-sleep")
    func allowSleep() async {
        let run = Run()
        #expect(await run("allow-sleep") == 0)
        #expect(run.helper.sent.get() == [.allowSleep])
    }
}
