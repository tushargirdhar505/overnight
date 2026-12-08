import Foundation
import LidlessCore

/// What the guards read from the Mac at one moment.
public struct Readings: Equatable, Sendable {
    public var battery: BatteryStatus?
    public var thermal: ThermalLevel
    public var lidClosed: Bool
    public var online: Bool

    public init(battery: BatteryStatus?, thermal: ThermalLevel, lidClosed: Bool, online: Bool) {
        self.battery = battery
        self.thermal = thermal
        self.lidClosed = lidClosed
        self.online = online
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

    private let helper: HelperMessaging
    private let now: @Sendable () -> ContinuousClock.Instant
    private let read: @Sendable () -> Readings
    private let onChange: @Sendable (EngineSnapshot) -> Void

    private var tracker = SessionTracker()
    private var planner = HeartbeatPlanner()
    private var settings: PolicySettings
    private var paused = false
    private var offlineSince: ContinuousClock.Instant?
    public private(set) var snapshot: EngineSnapshot

    public init(helper: HelperMessaging, settings: PolicySettings = PolicySettings(),
                now: @escaping @Sendable () -> ContinuousClock.Instant,
                read: @escaping @Sendable () -> Readings,
                onChange: @escaping @Sendable (EngineSnapshot) -> Void = { _ in }) {
        self.helper = helper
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
    public func handle(_ request: BridgeRequest) async -> BridgeResponse {
        await receive(request.payload)
        return BridgeResponse(id: request.id, decision: .none)
    }

    /// One hook event (raw JSON). Bad input is ignored.
    public func receive(_ payload: String) async {
        guard let event = try? HookEvent.parse(Data(payload.utf8)) else { return }
        tracker.record(event, at: now())
        _ = await tick()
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
