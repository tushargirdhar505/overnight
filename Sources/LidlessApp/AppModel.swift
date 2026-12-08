import AppKit
import Foundation
import LidlessCore
import LidlessSystem

/// Wires the tested pieces together for the menu bar: socket server → engine → helper,
/// a 5-second tick, readers, settings, and the hook installer. No logic of its own.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var snapshot: EngineSnapshot?
    @Published private(set) var hooks: HookInstallStatus?
    @Published private(set) var helperInstall: HelperInstallStatus = .notRegistered
    @Published private(set) var problem: String?
    @Published var paused = false {
        didSet { let value = paused; Task { await engine.setPaused(value) } }
    }
    @Published var allowLidClosedOnBattery: Bool {
        didSet {
            UserDefaults.standard.set(allowLidClosedOnBattery, forKey: Keys.allowLidClosedOnBattery)
            let settings = Self.settings(allowLidClosed: allowLidClosedOnBattery)
            Task { await engine.setSettings(settings) }
        }
    }

    private enum Keys { static let allowLidClosedOnBattery = "allowLidClosedOnBattery" }

    let engine: AppEngine
    private let network = NetworkMonitor()
    private let installer = SMAppServiceInstaller()
    private var server: UnixSocketServer?
    private var loop: Task<Void, Never>?
    private let home = NSHomeDirectory()

    /// The bridge shipped inside this app, which the Claude Code hooks point at.
    var bridgePath: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/lidless-bridge").path }
    private var settingsFile: ClaudeSettingsFile {
        ClaudeSettingsFile(path: ClaudeSettingsFile.defaultPath(environment: ProcessInfo.processInfo.environment,
                                                                homeDirectory: home))
    }

    init() {
        let allowLidClosed = UserDefaults.standard.bool(forKey: Keys.allowLidClosedOnBattery)
        allowLidClosedOnBattery = allowLidClosed

        // Only trust a helper signed by our own team.
        let team = CodeSigningIdentity.current()?.teamID
        let requirement = (try? CodeRequirement.make(identifier: HelperIdentity.helperIdentifier, teamID: team))
            ?? #"identifier "dev.lidless.helper""#
        let link = EngineLink()
        let client = HelperXPCClient(serverRequirement: requirement) {
            Task { await link.engine?.helperDisconnected() }
        }

        network.start()
        let readings = SystemReadings(network: network)
        engine = AppEngine(helper: client, settings: Self.settings(allowLidClosed: allowLidClosed),
                           now: { .now }, read: { readings.read() },
                           onChange: { snapshot in
                               Task { @MainActor in link.model?.snapshot = snapshot }
                           })
        link.engine = engine
        link.model = self

        startServer()
        refreshStatuses()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.engine.tick()
                self?.refreshStatuses()
                try? await Task.sleep(for: .seconds(5))
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: nil) { [engine] _ in
            Self.blockingShutdown(engine)
        }
    }

    private static func settings(allowLidClosed: Bool) -> PolicySettings {
        PolicySettings(allowLidClosedOnBattery: allowLidClosed)
    }

    private func startServer() {
        do {
            try BridgeDirectory.prepare(BridgeDirectory.directory(homeDirectory: home))
            let engine = self.engine
            let server = UnixSocketServer(path: BridgeDirectory.socketPath(homeDirectory: home)) { await engine.handle($0) }
            try server.start()
            self.server = server
        } catch UnixSocketError.addressInUse {
            problem = "Another copy of Lidless is already running."
        } catch {
            problem = "Couldn't listen for Claude Code: \(error)"
        }
    }

    func refreshStatuses() {
        hooks = try? settingsFile.status(bridgePath: bridgePath)
        helperInstall = installer.status
    }

    // MARK: - Menu actions

    func installHooks() {
        do {
            _ = try settingsFile.installHooks(bridgePath: bridgePath)
            problem = nil
        } catch {
            problem = "Couldn't install the Claude Code hooks: \(error)"
        }
        refreshStatuses()
    }

    func removeHooks() {
        _ = try? settingsFile.uninstallHooks()
        refreshStatuses()
    }

    func installHelper() {
        try? installer.register()
        if installer.status == .requiresApproval { installer.openApprovalSettings() }
        refreshStatuses()
    }

    func quit() {
        Task {
            loop?.cancel()
            await engine.shutdown()   // let the Mac sleep now, not in 90 s
            server?.stop()
            NSApplication.shared.terminate(nil)
        }
    }

    /// Logout, restart, `kill`: give the helper a quick "allow sleep" (max 2 s).
    /// If even that fails, the helper's lease runs out on its own.
    nonisolated private static func blockingShutdown(_ engine: AppEngine) {
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            await engine.shutdown()
            done.signal()
        }
        _ = done.wait(timeout: .now() + 2)
    }
}

/// Connects callbacks created before `init` finishes: the XPC disconnect handler needs the
/// engine (created after the client), and the engine's change callback needs the model.
private final class EngineLink: @unchecked Sendable {
    var engine: AppEngine?
    weak var model: AppModel?
}
