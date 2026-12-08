/// App side of the lease: turns policy decisions into helper messages.
/// Renews well before the lease runs out, and sends only when something changes or is due.
public struct HeartbeatPlanner: Sendable {
    public static let lease: Duration = .seconds(90)
    public static let renewEvery: Duration = .seconds(30)

    private enum Sent: Equatable { case keepAwake(ContinuousClock.Instant), allowSleep }
    private var last: Sent?

    public init() {}

    /// The message to send now, or nil if the helper is already up to date.
    public mutating func next(_ decision: PolicyDecision, now: ContinuousClock.Instant) -> HelperRequest? {
        switch decision {
        case .stayAwake:
            if case .keepAwake(let at) = last, now - at < Self.renewEvery { return nil }
            last = .keepAwake(now)
            return .keepAwake(leaseSeconds: Int(Self.lease.components.seconds))
        case .allowSleep:
            // Also sent on first launch: a crashed previous run may have left a lease behind.
            if last == .allowSleep { return nil }
            last = .allowSleep
            return .allowSleep
        }
    }

    /// If the helper's actual state doesn't match what we last asked for (e.g. pmset failed),
    /// resend on the next call. A refusal (battery/heat) is respected until the normal renewal.
    public mutating func received(_ reply: HelperReply) {
        guard reply.refused == nil, let last else { return }
        let asked = if case .keepAwake = last { true } else { false }
        if reply.sleepDisabled != asked { self.last = nil }
    }

    /// The helper didn't get the message: send again next time.
    public mutating func sendFailed() {
        last = nil
    }
}
