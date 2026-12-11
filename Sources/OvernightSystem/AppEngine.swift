import Foundation
import OvernightCore

/// What the guards read from the Mac at one moment.
public struct Readings: Equatable, Sendable {
    public var battery: BatteryStatus?
    public var thermal: ThermalLevel
    public var lidClosed: Bool
    public var online: Bool
    /// Seconds since the last keyboard or mouse input.
    public var idleSeconds: Double
    public var screenLocked: Bool
    /// Idle this long counts as away (from Settings; the engine fills it in).
    public var awayAfterIdleSeconds: Double = ApprovalRoute.awayAfterIdleSeconds

    public init(battery: BatteryStatus?, thermal: ThermalLevel, lidClosed: Bool, online: Bool,
                idleSeconds: Double = 0, screenLocked: Bool = false) {
        self.battery = battery
        self.thermal = thermal
        self.lidClosed = lidClosed
        self.online = online
        self.idleSeconds = idleSeconds
        self.screenLocked = screenLocked
    }

    /// Nobody at the Mac: approvals and notifications go to the phone.
    public var userAway: Bool {
        ApprovalRoute.isAway(lidClosed: lidClosed, idleSeconds: idleSeconds, screenLocked: screenLocked,
                             awayAfterIdleSeconds: awayAfterIdleSeconds)
    }
}

/// The app's view of the root helper, from its last reply.
public enum HelperLink: Equatable, Sendable {
    case unknown
    case ok(sleepDisabled: Bool)
    case refused(RefusalReason)
    case unreachable
}

/// Everything the menu shows.
public struct EngineSnapshot: Equatable, Sendable {
    public var decision: PolicyDecision
    /// Oldest first.
    public var sessions: [TrackedSession]
    public var readings: Readings
    public var helper: HelperLink
    public var paused: Bool
    public var settings: PolicySettings
    public var offlineFor: Duration
    /// What happened while you were away, until you dismiss it.
    public var awayReport: AwayReport? = nil
}

/// The app's brain: hook events in → sessions → policy (with battery, heat, lid, network)
/// → lease heartbeats to the root helper. An actor, so events and timer ticks never interleave.
public actor AppEngine {
    public static let helperTimeout: Duration = .seconds(5)
    public static let phoneDenyReason = "Denied from your phone (Overnight)."

    private let helper: HelperMessaging
    private let phone: PhoneLink?
    /// Where alerts go: the given sender, else the phone.
    private let alerts: AlertSending?
    private var phoneApprovals = true
    private var stuck = StuckDetector()
    private var offline = OfflineTracker()
    private var journal = AwayJournal()
    /// Alerts produced during a tick, sent at its end (sending waits on the network).
    private var outbox: [Alert] = []
    private let now: @Sendable () -> ContinuousClock.Instant
    private let read: @Sendable () -> Readings
    private let onChange: @Sendable (EngineSnapshot) -> Void

    private var tracker = SessionTracker()
    private var planner = HeartbeatPlanner()
    private var settings: PolicySettings
    private var awayAfterIdleSeconds = ApprovalRoute.awayAfterIdleSeconds
    private var paused = false
    private var offlineSince: ContinuousClock.Instant?
    public private(set) var snapshot: EngineSnapshot

    public init(helper: HelperMessaging, phone: PhoneLink? = nil, alerts: AlertSending? = nil,
                settings: PolicySettings = PolicySettings(),
                now: @escaping @Sendable () -> ContinuousClock.Instant,
                read: @escaping @Sendable () -> Readings,
                onChange: @escaping @Sendable (EngineSnapshot) -> Void = { _ in }) {
        self.helper = helper
        self.phone = phone
        self.alerts = alerts ?? phone
        self.settings = settings
        self.now = now
        self.read = read
        self.onChange = onChange
        snapshot = EngineSnapshot(decision: .allowSleep(.idle), sessions: [],
                                  readings: Readings(battery: nil, thermal: .nominal, lidClosed: false, online: true),
                                  helper: .unknown, paused: false, settings: settings, offlineFor: .zero)
    }

    // MARK: - Inputs

    /// The bridge socket handler. Updates (and tells the helper) before answering, so the Mac
    /// is already being kept awake by the time the agent carries on.
    ///
    /// A permission request while you're away waits here for your phone. The engine is an
    /// actor, but awaiting the phone suspends it, so other hooks and the timer keep running.
    public func handle(_ request: BridgeRequest) async -> BridgeResponse {
        guard let event = await receive(request.payload) else {
            return BridgeResponse(id: request.id, decision: .none)
        }
        let r = snapshot.readings
        Log.engine.info("hook \(String(describing: event.kind), privacy: .public) agent=\(event.agent.rawValue, privacy: .public) lid=\(r.lidClosed, privacy: .public) locked=\(r.screenLocked, privacy: .public) idle=\(Int(r.idleSeconds), privacy: .public)s away=\(r.userAway, privacy: .public)")
        switch event.kind {
        case .permissionRequest:
            return BridgeResponse(id: request.id, decision: .none).with(await askPhone(event, requestID: request.id))
        case .stop:
            // Only when you're really away (lid closed or screen locked), and not while
            // background work is still running: Claude will continue.
            if let alerts, r.lidClosed || r.screenLocked, (event.backgroundTaskCount ?? 0) == 0 {
                await alerts.send(Alerts.finished(folder: event.label, lastMessage: event.lastMessage))
            }
        case .sessionEnd:
            await phone?.sessionEnded(event.sessionID)
        default:
            break
        }
        return BridgeResponse(id: request.id, decision: .none)
    }

    /// One hook event (raw JSON). Bad input is ignored.
    @discardableResult
    public func receive(_ payload: String) async -> HookEvent? {
        guard let event = try? HookEvent.parse(Data(payload.utf8)) else { return nil }
        let time = now()
        tracker.record(event, at: time)
        journal.record(event, at: time)
        if let alert = stuck.record(event, at: time) { noteStuck(alert) }
        _ = await tick()
        return event
    }

    public func dismissAwayReport() {
        snapshot.awayReport = nil
        onChange(snapshot)
    }

    private func noteStuck(_ alert: StuckAlert) {
        Log.engine.info("stuck: \(String(describing: alert), privacy: .private)")
        journal.recordStuck()
        if snapshot.readings.userAway { outbox.append(Alerts.stuck(alert)) }
    }

    public func setPhoneApprovals(_ value: Bool) {
        phoneApprovals = value
    }

    private func askPhone(_ event: HookEvent, requestID: String) async -> BridgeDecision {
        guard let phone, let tool = event.toolName else { return .none }
        let r = snapshot.readings
        let route = ApprovalRoute.decide(toolName: tool, phonePaired: await phone.isReady, enabled: phoneApprovals,
                                         lidClosed: r.lidClosed, idleSeconds: r.idleSeconds, screenLocked: r.screenLocked,
                                         awayAfterIdleSeconds: r.awayAfterIdleSeconds)
        guard route == .phone else {
            Log.engine.info("approval → Mac (\(String(describing: route), privacy: .public))")
            return .none
        }
        let decision = await phone.approve(event, requestID: requestID)
        Log.engine.info("approval → phone, answer: \(decision.rawValue, privacy: .public)")
        journal.recordApproval(decision == .allow ? .allow : decision == .deny ? .deny : nil)
        return decision
    }

    public func setPaused(_ value: Bool) async {
        paused = value
        _ = await tick()
    }

    /// Everything from the Settings window. Watchdog counts so far are kept.
    public func apply(_ value: OvernightSettings) async {
        settings = value.policy
        awayAfterIdleSeconds = value.awayAfterIdleSeconds
        stuck.stallAfter = value.stallAfter
        stuck.loopThreshold = value.loopRepeats
        journal.minimumAway = value.awayReportAfter
        _ = await tick()
    }

    public func setSettings(_ value: PolicySettings) async {
        settings = value
        _ = await tick()
    }

    /// The XPC link dropped: the helper may have restarted and forgotten the lease.
    public func helperDisconnected() {
        planner.sendFailed()
        snapshot.helper = .unreachable
    }

    /// Before quitting: let the Mac sleep now rather than waiting for the lease to run out.
    public func shutdown() async {
        await phone?.shutdown()
        paused = true
        record(await helper.send(.allowSleep, timeout: Self.helperTimeout))
    }

    // MARK: - The loop

    /// Called every few seconds by the app, and after every event.
    @discardableResult
    public func tick() async -> EngineSnapshot {
        let time = now()
        var readings = read()
        readings.awayAfterIdleSeconds = awayAfterIdleSeconds
        tracker.pruneStale(now: time)

        if readings.online {
            offlineSince = nil
        } else if offlineSince == nil {
            offlineSince = time
        }
        let offlineFor = offlineSince.map { time - $0 } ?? .zero
        switch offline.update(online: readings.online, lidClosed: readings.lidClosed, at: time) {
        case .wentOffline:
            Log.engine.info("network: offline (lid=\(readings.lidClosed, privacy: .public))")
        case .cameBackQuickly:
            Log.engine.info("network: back after a short drop")
        case .cameBack(let after, let lidClosed):
            Log.engine.info("network: back after \(Int(after.components.seconds), privacy: .public)s (lid closed during drop: \(lidClosed, privacy: .public))")
            journal.recordOffline(after)
            if lidClosed || readings.userAway { outbox.append(Alerts.backOnline(after: after, lidClosed: lidClosed)) }
        case nil:
            break
        }

        let decision = Policy.decide(PolicyInput(
            battery: readings.battery, thermal: readings.thermal,
            activeSessions: tracker.workingCount, offlineFor: offlineFor,
            lidClosed: readings.lidClosed, settings: settings, paused: paused))

        if case .allowSleep(let reason) = decision, tracker.workingCount > 0,
           [.batteryLow, .tooHot, .offline, .lidClosedOnBattery].contains(reason) {
            journal.recordSleep(reason)
        }
        for alert in stuck.check(sessions: Array(tracker.sessions.values), at: time) { noteStuck(alert) }
        var report = snapshot.awayReport
        if let fresh = journal.update(away: readings.userAway, at: time) {
            Log.engine.info("away report: \(fresh.sessions.count, privacy: .public) sessions")
            report = fresh
            outbox.append(Alerts.awayReport(fresh))
        }

        if let request = planner.next(decision, now: time) {
            record(await helper.send(request, timeout: Self.helperTimeout))
        }

        snapshot = EngineSnapshot(
            decision: decision,
            sessions: tracker.sessions.values.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) },
            readings: readings, helper: snapshot.helper, paused: paused,
            settings: settings, offlineFor: offlineFor, awayReport: report)
        onChange(snapshot)
        // Last, after the snapshot is complete: these may wait on the network.
        let pending = outbox
        outbox = []
        if let alerts { for alert in pending { await alerts.send(alert) } }
        await phone?.tick()
        return snapshot
    }

    private func record(_ result: Result<HelperReply, HelperClientError>) {
        switch result {
        case .success(let reply):
            planner.received(reply)
            snapshot.helper = reply.refused.map { .refused($0) } ?? .ok(sleepDisabled: reply.sleepDisabled)
        case .failure:
            planner.sendFailed()
            snapshot.helper = .unreachable
        }
    }
}

private extension BridgeResponse {
    func with(_ decision: BridgeDecision) -> BridgeResponse {
        BridgeResponse(id: id, decision: decision, reason: decision == .deny ? AppEngine.phoneDenyReason : nil)
    }
}
