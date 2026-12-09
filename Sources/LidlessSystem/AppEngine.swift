import Foundation
import LidlessCore

/// What the guards read from the Mac at one moment.
public struct Readings: Equatable, Sendable {
    public var battery: BatteryStatus?
    public var thermal: ThermalLevel
    public var lidClosed: Bool
    public var online: Bool
    /// Seconds since the last keyboard or mouse input.
    public var idleSeconds: Double
    public var screenLocked: Bool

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
        ApprovalRoute.isAway(lidClosed: lidClosed, idleSeconds: idleSeconds, screenLocked: screenLocked)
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
}

/// The app's brain: hook events in → sessions → policy (with battery, heat, lid, network)
/// → lease heartbeats to the root helper. An actor, so events and timer ticks never interleave.
public actor AppEngine {
    public static let helperTimeout: Duration = .seconds(5)
    public static let phoneDenyReason = "Denied from your phone (Lidless)."

    private let helper: HelperMessaging
    private let phone: PhoneLink?
    private var phoneApprovals = true
    private let now: @Sendable () -> ContinuousClock.Instant
    private let read: @Sendable () -> Readings
    private let onChange: @Sendable (EngineSnapshot) -> Void

    private var tracker = SessionTracker()
    private var planner = HeartbeatPlanner()
    private var settings: PolicySettings
    private var paused = false
    private var offlineSince: ContinuousClock.Instant?
    public private(set) var snapshot: EngineSnapshot

    public init(helper: HelperMessaging, phone: PhoneLink? = nil, settings: PolicySettings = PolicySettings(),
                now: @escaping @Sendable () -> ContinuousClock.Instant,
                read: @escaping @Sendable () -> Readings,
                onChange: @escaping @Sendable (EngineSnapshot) -> Void = { _ in }) {
        self.helper = helper
        self.phone = phone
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
        Log.engine.info("hook \(String(describing: event.kind), privacy: .public) lid=\(r.lidClosed, privacy: .public) locked=\(r.screenLocked, privacy: .public) idle=\(Int(r.idleSeconds), privacy: .public)s away=\(r.userAway, privacy: .public)")
        switch event.kind {
        case .permissionRequest:
            return BridgeResponse(id: request.id, decision: .none).with(await askPhone(event, requestID: request.id))
        case .stop:
            // Not finished while background work is still running: Claude will continue.
            if let phone, snapshot.readings.userAway, (event.backgroundTaskCount ?? 0) == 0 {
                await phone.notify(PhoneText.finished(folder: event.cwd.map { URL(fileURLWithPath: $0).lastPathComponent },
                                                      lastMessage: event.lastMessage))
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
        tracker.record(event, at: now())
        _ = await tick()
        return event
    }

    public func setPhoneApprovals(_ value: Bool) {
        phoneApprovals = value
    }

    private func askPhone(_ event: HookEvent, requestID: String) async -> BridgeDecision {
        guard let phone, let tool = event.toolName else { return .none }
        let r = snapshot.readings
        let route = ApprovalRoute.decide(toolName: tool, phonePaired: await phone.isReady, enabled: phoneApprovals,
                                         lidClosed: r.lidClosed, idleSeconds: r.idleSeconds, screenLocked: r.screenLocked)
        guard route == .phone else {
            Log.engine.info("approval → Mac (\(String(describing: route), privacy: .public))")
            return .none
        }
        let decision = await phone.approve(event, requestID: requestID)
        Log.engine.info("approval → phone, answer: \(decision.rawValue, privacy: .public)")
        return decision
    }

    public func setPaused(_ value: Bool) async {
        paused = value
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
        let readings = read()
        tracker.pruneStale(now: time)

        if readings.online {
            offlineSince = nil
        } else if offlineSince == nil {
            offlineSince = time
        }
        let offlineFor = offlineSince.map { time - $0 } ?? .zero

        let decision = Policy.decide(PolicyInput(
            battery: readings.battery, thermal: readings.thermal,
            activeSessions: tracker.workingCount, offlineFor: offlineFor,
            lidClosed: readings.lidClosed, settings: settings, paused: paused))

        if let request = planner.next(decision, now: time) {
            record(await helper.send(request, timeout: Self.helperTimeout))
        }

        snapshot = EngineSnapshot(
            decision: decision,
            sessions: tracker.sessions.values.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) },
            readings: readings, helper: snapshot.helper, paused: paused,
            settings: settings, offlineFor: offlineFor)
        onChange(snapshot)
        // Last, after the snapshot is complete: this may wait on the network.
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
