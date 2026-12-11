import AppKit
import Foundation
import OvernightCore
import OvernightSystem

/// Wires the tested pieces together for the menu bar: socket server → engine → helper,
/// a 5-second tick, readers, settings, and the hook installer. No logic of its own.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var snapshot: EngineSnapshot?
    @Published private(set) var hooks: HookInstallStatus?
    @Published private(set) var codexHooks: HookInstallStatus?
    /// Codex is on this Mac (its settings folder exists) or already connected.
    @Published private(set) var codexAvailable = false
    @Published private(set) var notice: String?
    @Published private(set) var helperInstall: HelperInstallStatus = .notRegistered
    @Published private(set) var problem: String?
    @Published var paused = false {
        didSet { let value = paused; Task { await engine.setPaused(value) } }
    }
    /// Everything in the Settings window (and the menu's lid toggle). Saved on every change.
    @Published var settings: OvernightSettings {
        didSet {
            guard settings != oldValue else { return }
            let value = settings.clamped()
            settingsStore.save(value)
            Task { await engine.apply(value) }
        }
    }
    private let settingsStore = SettingsStore()

    // Launch at login: macOS keeps the truth, read it again whenever Settings opens.
    private let loginItem = LaunchAtLogin()
    @Published private(set) var launchAtLogin: LaunchAtLogin.State = .off
    @Published private(set) var launchAtLoginError: String?

    @Published private(set) var phone: PhoneState = .notConnected
    @Published private(set) var phoneError: String?
    @Published private(set) var phoneBusy = false
    @Published var phoneApprovals: Bool {
        didSet {
            UserDefaults.standard.set(phoneApprovals, forKey: Keys.phoneApprovals)
            let value = phoneApprovals
            Task { await engine.setPhoneApprovals(value) }
        }
    }

    enum PhoneState: Equatable {
        case notConnected
        case pairing(PhoneSetup.Connected)
        case connected(username: String)
    }

    private enum Keys {
        static let phoneApprovals = "phoneApprovalsWhenAway"
        static let phoneChatID = "phoneChatID"
        static let phoneBotUsername = "phoneBotUsername"
        static let ntfyEnabled = "ntfyEnabled"
        static let ntfyServer = "ntfyServer"
    }

    let engine: AppEngine
    let phoneLink: PhoneLink
    private let alertRouter: AlertRouter
    private let ntfyTopicStore = KeychainStore(service: PhoneSetup.keychainService, account: "ntfy-topic")

    // ntfy: optional second alert channel.
    @Published var ntfyEnabled: Bool {
        didSet { UserDefaults.standard.set(ntfyEnabled, forKey: Keys.ntfyEnabled); applyNtfy() }
    }
    @Published var ntfyServer: String {
        didSet { UserDefaults.standard.set(ntfyServer, forKey: Keys.ntfyServer) }
    }
    @Published private(set) var ntfyTopic = ""
    @Published private(set) var ntfyStatus: String?
    private var ntfyClient: NtfyClient?
    private let phoneSetup: PhoneSetup
    private var phoneTask: Task<Void, Never>?
    private let network = NetworkMonitor()
    private let installer = HelperInstallers.make(teamID: CodeSigningIdentity.current()?.teamID,
                                                  bundlePath: Bundle.main.bundlePath)
    /// Set when the app runs from a temporary copy (opened in Downloads).
    private let locationProblem = AppLocation.problem(bundlePath: Bundle.main.bundlePath)
    private var server: UnixSocketServer?
    private var loop: Task<Void, Never>?
    private let home = NSHomeDirectory()

    /// The bridge shipped inside this app, which the Claude Code hooks point at.
    var bridgePath: String { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/overnight-bridge").path }
    private var settingsFile: ClaudeSettingsFile {
        ClaudeSettingsFile(path: ClaudeSettingsFile.defaultPath(environment: ProcessInfo.processInfo.environment,
                                                                homeDirectory: home))
    }

    private var codexFile: ClaudeSettingsFile {
        ClaudeSettingsFile(path: ClaudeSettingsFile.codexHooksPath(environment: ProcessInfo.processInfo.environment,
                                                                   homeDirectory: home),
                           target: .codex)
    }

    init() {
        // Overnight used to be Lidless: bring its settings and phone pairing across (once).
        let moved = LegacyMigration.live(newKeychainService: PhoneSetup.keychainService).run()
        if !moved.alreadyDone {
            Log.engine.info("moved from Lidless: \(moved.movedSettings, privacy: .public) settings, \(moved.movedSecrets, privacy: .public) secrets, failed: \(moved.failedSecrets.joined(separator: ","), privacy: .public)")
        }
        let defaults = UserDefaults.standard
        let saved = SettingsStore().load()
        settings = saved
        let approvals = defaults.object(forKey: Keys.phoneApprovals) as? Bool ?? true
        phoneApprovals = approvals

        // Only trust a helper signed by our own team.
        let team = CodeSigningIdentity.current()?.teamID
        let requirement = (try? CodeRequirement.make(identifier: HelperIdentity.helperIdentifier, teamID: team))
            ?? #"identifier "tech.tushargirdhar.overnight.helper""#
        let link = EngineLink()
        let client = HelperXPCClient(serverRequirement: requirement) {
            Task { await link.engine?.helperDisconnected() }
        }

        // The phone: bot token from the Keychain, paired chat from preferences.
        let store = KeychainStore(service: PhoneSetup.keychainService, account: PhoneSetup.keychainAccount)
        let bot = try? PhoneSetup.savedBot(store: store)
        let chatID = bot == nil ? nil : (defaults.object(forKey: Keys.phoneChatID) as? NSNumber)?.int64Value
        phoneLink = PhoneLink(
            bot: bot, chatID: chatID, now: { .now },
            statusText: {
                guard let engine = link.engine else { return "Starting…" }
                return MenuText.phoneStatus(await engine.snapshot)
            },
            setPaused: { value in await MainActor.run { link.model?.paused = value } },
            onPairingChange: { chat in
                if let chat { UserDefaults.standard.set(NSNumber(value: chat), forKey: Keys.phoneChatID) }
                else { UserDefaults.standard.removeObject(forKey: Keys.phoneChatID) }
                Task { @MainActor in link.model?.pairingChanged(chat) }
            })
        phoneSetup = PhoneSetup(store: store, link: phoneLink)
        if chatID != nil, let name = defaults.string(forKey: Keys.phoneBotUsername) {
            phone = .connected(username: name)
        }

        network.start()
        let readings = SystemReadings(network: network)
        alertRouter = AlertRouter(channels: [phoneLink])
        ntfyEnabled = defaults.bool(forKey: Keys.ntfyEnabled)
        ntfyServer = defaults.string(forKey: Keys.ntfyServer) ?? ""
        engine = AppEngine(helper: client, phone: phoneLink, alerts: alertRouter, settings: saved.policy,
                           now: { .now }, read: { readings.read() },
                           onChange: { snapshot in
                               Task { @MainActor in link.model?.snapshot = snapshot }
                           })
        link.engine = engine
        link.model = self
        Task { [engine] in
            await engine.apply(saved)
            await engine.setPhoneApprovals(approvals)
        }
        phoneTask = Task { [phoneLink] in await phoneLink.run() }
        ntfyTopic = (try? ntfyTopicStore.read()) ?? ""
        applyNtfy()

        startServer()
        if let locationProblem { problem = locationProblem }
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

    private func startServer() {
        do {
            try BridgeDirectory.prepare(BridgeDirectory.directory(homeDirectory: home))
            let engine = self.engine
            let server = UnixSocketServer(path: BridgeDirectory.socketPath(homeDirectory: home)) { await engine.handle($0) }
            try server.start()
            self.server = server
        } catch UnixSocketError.addressInUse {
            problem = "Another copy of Overnight is already running."
        } catch {
            problem = "Couldn't listen for Claude Code: \(error)"
        }
    }

    func refreshStatuses() {
        hooks = try? settingsFile.status(bridgePath: bridgePath)
        codexHooks = try? codexFile.status(bridgePath: bridgePath)
        let codexFolder = (codexFile.path as NSString).deletingLastPathComponent
        codexAvailable = FileManager.default.fileExists(atPath: codexFolder) || (codexHooks ?? .notInstalled) != .notInstalled
        helperInstall = installer.status
    }

    // MARK: - Menu actions

    func installHooks() {
        if let locationProblem { problem = locationProblem; return }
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

    static let codexTrustNotice = "Codex: approve Overnight's hooks once, in Codex → Settings → Hooks (or /hooks in the terminal)."

    func installCodexHooks() {
        if let locationProblem { problem = locationProblem; return }
        do {
            _ = try codexFile.installHooks(bridgePath: bridgePath)
            problem = nil
            notice = Self.codexTrustNotice
        } catch {
            problem = "Couldn't install the Codex hooks: \(error)"
        }
        refreshStatuses()
    }

    func removeCodexHooks() {
        _ = try? codexFile.uninstallHooks()
        notice = nil
        refreshStatuses()
    }

    func dismissNotice() { notice = nil }

    func installHelper() {
        if let locationProblem { problem = locationProblem; return }
        do {
            try installer.register()
        } catch let failure as PasswordHelperInstaller.Failure {
            problem = failure.message
        } catch {
            // SMAppService throws while it waits for approval: the status says what's next.
        }
        if installer.status == .requiresApproval { installer.openApprovalSettings() }
        refreshStatuses()
    }

    // MARK: - Phone

    func connectPhone(token: String) {
        phoneBusy = true
        phoneError = nil
        Task {
            let result = await phoneSetup.connect(token: token)
            phoneBusy = false
            switch result {
            case .success(let connected):
                UserDefaults.standard.set(connected.username, forKey: Keys.phoneBotUsername)
                phone = .pairing(connected)
            case .failure(let failure):
                phoneError = failure.message
            }
        }
    }

    func newPairingCode() {
        guard case .pairing(let current) = phone else { return }
        Task {
            if let fresh = await phoneSetup.restartPairing(username: current.username) { phone = .pairing(fresh) }
        }
    }

    func disconnectPhone() {
        Task {
            await phoneSetup.disconnect()
            UserDefaults.standard.removeObject(forKey: Keys.phoneBotUsername)
            phone = .notConnected
            phoneError = nil
        }
    }

    // MARK: - ntfy

    /// Applies the current settings. Turning ntfy on the first time makes a random topic.
    func applyNtfy() {
        if ntfyEnabled, ntfyTopic.isEmpty { newNtfyTopic(); return }
        switch NtfySetup.client(enabled: ntfyEnabled, server: ntfyServer, topic: ntfyTopic) {
        case .success(let client):
            ntfyClient = client
            alertRouter.setExtra(client)
            ntfyStatus = nil
        case .failure(let problem):
            ntfyClient = nil
            alertRouter.setExtra(nil)
            ntfyStatus = problem.message
        }
    }

    func newNtfyTopic() {
        let topic = Ntfy.randomTopic()
        try? ntfyTopicStore.write(topic)
        ntfyTopic = topic
        applyNtfy()
    }

    var ntfySubscribeURL: URL? {
        ntfyClient.flatMap { Ntfy.subscribeURL(server: $0.server, topic: $0.topic) }
    }

    func sendNtfyTest() {
        guard let client = ntfyClient else { return }
        ntfyStatus = "Sending…"
        Task {
            do {
                try await client.publish(Alert(title: "👋 Test from Overnight",
                                               body: "Stuck agents, network drops and your away report will arrive here."))
                ntfyStatus = "Sent. Check the ntfy app."
            } catch NtfyClient.Failure.rejected(let reason) {
                ntfyStatus = "The server refused it: \(reason)"
            } catch {
                ntfyStatus = "Couldn't reach the server."
            }
        }
    }

    // MARK: - Away report

    func refreshLaunchAtLogin() {
        launchAtLogin = loginItem.state
    }

    func setLaunchAtLogin(_ on: Bool) {
        switch loginItem.set(on) {
        case .success(let state):
            launchAtLogin = state
            launchAtLoginError = nil
        case .failure(let failure):
            launchAtLogin = loginItem.state
            launchAtLoginError = failure.message
        }
    }

    func restoreDefaultSettings() {
        settings = OvernightSettings()
    }

    func dismissAwayReport() {
        Task { await engine.dismissAwayReport() }
    }

    func sendTestMessage() {
        Task { await phoneLink.notify("👋 Test from Overnight. When you're away from your Mac, Claude's permission requests arrive here with Allow and Deny buttons.") }
    }

    fileprivate func pairingChanged(_ chat: Int64?) {
        if chat != nil, let name = UserDefaults.standard.string(forKey: Keys.phoneBotUsername) {
            phone = .connected(username: name)
        } else if chat == nil, case .connected = phone {
            phone = .notConnected
        }
    }

    func quit() {
        Task {
            loop?.cancel()
            phoneTask?.cancel()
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

extension AppModel {
    var phoneLine: String {
        phoneStateLine + (ntfyEnabled ? " · ntfy on" : "")
    }

    private var phoneStateLine: String {
        switch phone {
        case .notConnected: "Phone: not connected"
        case .pairing: "Phone: waiting for pairing…"
        case .connected(let name): "Phone: @\(name)" + (phoneApprovals ? " · approvals when away" : " · notifications only")
        }
    }

    var phoneMenuTitle: String {
        if case .notConnected = phone { "Connect phone…" } else { "Phone settings…" }
    }
}
