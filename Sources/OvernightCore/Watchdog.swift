/// What the root helper can see for itself, independent of the app.
public struct HelperSafety: Equatable, Sendable {
    /// nil = no battery (desktop Mac).
    public let battery: BatteryStatus?
    public let thermal: ThermalLevel

    public init(battery: BatteryStatus?, thermal: ThermalLevel) {
        self.battery = battery
        self.thermal = thermal
    }

    /// The helper's last-line backstop. The app's policy is stricter; this only
    /// catches the app being wrong, stale or compromised.
    var danger: RefusalReason? {
        if let battery, battery.onBattery, battery.percent <= PolicySettings.hardMinimumBatteryFloor {
            return .batteryLow
        }
        if thermal >= .critical { return .tooHot }
        return nil
    }
}

public enum RefusalReason: String, Codable, Equatable, Sendable {
    case batteryLow, tooHot
}

public enum LeaseResult: Equatable, Sendable {
    case accepted
    case refused(RefusalReason)
}

/// The root helper's dead-man's switch. The Mac stays awake only while the app keeps
/// renewing a short lease; if the app crashes, hangs or is killed, the lease runs out
/// and sleep comes back on its own.
public struct Watchdog: Sendable {
    public static let minLease: Duration = .seconds(10)
    public static let maxLease: Duration = .seconds(300)

    public private(set) var leaseExpiry: ContinuousClock.Instant?

    public init() {}

    public var wantsSleepDisabled: Bool { leaseExpiry != nil }

    public mutating func keepAwake(for lease: Duration, now: ContinuousClock.Instant,
                                   safety: HelperSafety) -> LeaseResult {
        if let reason = safety.danger {
            leaseExpiry = nil
            return .refused(reason)
        }
        leaseExpiry = now + min(max(lease, Self.minLease), Self.maxLease)
        return .accepted
    }

    public mutating func allowSleep() {
        leaseExpiry = nil
    }

    /// Called every few seconds by the helper's timer.
    public mutating func tick(now: ContinuousClock.Instant, safety: HelperSafety) {
        guard let expiry = leaseExpiry else { return }
        if now >= expiry || safety.danger != nil { leaseExpiry = nil }
    }

    public func remaining(now: ContinuousClock.Instant) -> Duration? {
        leaseExpiry.map { max($0 - now, .zero) }
    }
}
