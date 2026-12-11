import Foundation
import OvernightCore

public enum HelperInstallStatus: Equatable, Sendable {
    case notRegistered, enabled, requiresApproval, notFound
}

/// Installing the root helper (real version: SMAppService).
public protocol HelperInstalling: Sendable {
    var status: HelperInstallStatus { get }
    func register() throws
    func unregister() throws
    func openApprovalSettings()
}

/// Sending messages to the root helper (real version: HelperXPCClient).
public protocol HelperMessaging: Sendable {
    func send(_ request: HelperRequest, timeout: Duration) async -> Result<HelperReply, HelperClientError>
}

extension HelperXPCClient: HelperMessaging {}

/// The Overnight app's terminal commands, until the menu bar UI exists.
/// Exit codes: 0 ok, 1 failed, 2 usage error.
public struct AppCommands: Sendable {
    public static let usage = """
        Usage:
          Overnight helper install     Install the root helper (asks for approval in System Settings)
          Overnight helper uninstall   Let the Mac sleep, then remove the helper
          Overnight helper status      Is the helper installed?
          Overnight status             What the helper is doing right now
          Overnight keep-awake SECONDS Keep the Mac awake (Ctrl-C to simulate a crash)
          Overnight allow-sleep        Let the Mac sleep now
        """
    static let maxKeepAwake = 86_400
    static let commands: Set<String> = ["helper", "status", "keep-awake", "allow-sleep", "help", "--help"]

    /// A terminal command? Otherwise the app starts its menu bar UI. macOS may pass its own
    /// flags (e.g. -NSDocumentRevisionsDebugMode from Xcode), which are not commands.
    public static func isCommand(_ arguments: [String]) -> Bool {
        arguments.first.map(commands.contains) ?? false
    }
    static let messageTimeout: Duration = .seconds(5)
    static let step: Duration = .seconds(5)

    let installer: HelperInstalling
    let helper: HelperMessaging
    let sleep: @Sendable (Duration) async -> Void
    let now: @Sendable () -> ContinuousClock.Instant
    let print: @Sendable (String) -> Void

    public init(installer: HelperInstalling, helper: HelperMessaging,
                sleep: @escaping @Sendable (Duration) async -> Void,
                now: @escaping @Sendable () -> ContinuousClock.Instant,
                print: @escaping @Sendable (String) -> Void) {
        self.installer = installer
        self.helper = helper
        self.sleep = sleep
        self.now = now
        self.print = print
    }

    public func run(_ arguments: [String]) async -> Int32 {
        switch (arguments.first, arguments.dropFirst().first) {
        case (nil, _), ("help", _), ("--help", _): print(Self.usage); return 0
        case ("helper", "status"): return helperStatus()
        case ("helper", "install"): return install()
        case ("helper", "uninstall"): return await uninstall()
        case ("status", _): return await status()
        case ("keep-awake", let value): return await keepAwake(value)
        case ("allow-sleep", _): return await allowSleep()
        default:
            print("Unknown command.\n\n" + Self.usage)
            return 2
        }
    }

    // MARK: - Helper installation

    private func helperStatus() -> Int32 {
        print("Helper: " + describe(installer.status))
        return 0
    }

    private func install() -> Int32 {
        if installer.status == .enabled {
            print("Already installed and enabled.")
            return 0
        }
        var failure: Error?
        do { try installer.register() } catch { failure = error }   // throws while awaiting approval

        switch installer.status {
        case .enabled:
            print("Installed. The helper is running.")
            return 0
        case .requiresApproval:
            print("""
                Almost done: macOS needs your approval.
                In System Settings → General → Login Items, turn on "Overnight" under "Allow in the Background".
                Then run: Overnight helper status
                """)
            installer.openApprovalSettings()
            return 0
        case .notRegistered, .notFound:
            print("Could not install the helper: \(failure.map { "\($0)" } ?? describe(installer.status))")
            return 1
        }
    }

    private func uninstall() async -> Int32 {
        _ = await helper.send(.allowSleep, timeout: Self.messageTimeout)   // best effort; helper also restores on exit
        do {
            try installer.unregister()
            print("Helper removed. Normal sleep is back.")
            return 0
        } catch {
            print("Could not remove the helper: \(error)")
            return 1
        }
    }

    private func describe(_ status: HelperInstallStatus) -> String {
        switch status {
        case .enabled: "installed and enabled"
        // macOS reports notFound for a helper that was never registered, plist or not.
        case .notRegistered, .notFound: "not installed (run: Overnight helper install)"
        case .requiresApproval: "waiting for your approval in System Settings → General → Login Items"
        }
    }

    // MARK: - Talking to the helper

    private func status() async -> Int32 {
        switch await helper.send(.status, timeout: Self.messageTimeout) {
        case .success(let reply): print(describe(reply)); return 0
        case .failure: print(unreachable); return 1
        }
    }

    private func allowSleep() async -> Int32 {
        switch await helper.send(.allowSleep, timeout: Self.messageTimeout) {
        case .success(let reply): print(describe(reply)); return 0
        case .failure: print(unreachable); return 1
        }
    }

    private func keepAwake(_ value: String?) async -> Int32 {
        guard let value, let seconds = Int(value), (1...Self.maxKeepAwake).contains(seconds) else {
            print("keep-awake needs a number of seconds between 1 and \(Self.maxKeepAwake).")
            return 2
        }
        let end = now() + .seconds(seconds)
        var planner = HeartbeatPlanner()
        var shown: String?

        while now() < end {
            if let request = planner.next(.stayAwake, now: now()) {
                guard case .success(let reply) = await helper.send(request, timeout: Self.messageTimeout) else {
                    print(unreachable)
                    return 1
                }
                planner.received(reply)
                if let refused = reply.refused {
                    print("The helper refused: " + (refused == .batteryLow ? "battery is too low." : "the Mac is too hot."))
                    return 1
                }
                let line = describe(reply)
                if line != shown { print(line); shown = line }
            }
            await sleep(min(Self.step, end - now()))
        }

        if case .success(let reply) = await helper.send(.allowSleep, timeout: Self.messageTimeout) {
            print("Done. " + describe(reply))
        }
        return 0
    }

    private var unreachable: String {
        "Could not reach the helper. Check with: Overnight helper status (to install: Overnight helper install)"
    }

    private func describe(_ reply: HelperReply) -> String {
        var text = "Sleep disabled: " + (reply.sleepDisabled ? "yes" : "no")
        if let left = reply.leaseRemainingSeconds { text += " (lease: \(left) s left)" }
        if let error = reply.error { text += " [helper error: \(error)]" }
        return text
    }
}
