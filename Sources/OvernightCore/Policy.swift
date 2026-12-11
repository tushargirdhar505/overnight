/// Battery reading at one moment. `nil` battery in `PolicyInput` means a desktop Mac.
public struct BatteryStatus: Equatable, Sendable {
    public let percent: Int
    public let onBattery: Bool

    public init(percent: Int, onBattery: Bool) {
        self.percent = percent
        self.onBattery = onBattery
    }
}

/// Mirrors `ProcessInfo.ThermalState`, but ordered and free of Foundation so it is easy to test.
public enum ThermalLevel: Int, Comparable, Sendable {
    case nominal, fair, serious, critical

    public static func < (lhs: ThermalLevel, rhs: ThermalLevel) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct PolicySettings: Equatable, Sendable {
    /// Overnight always lets the Mac sleep at or below this charge, whatever the user configures.
    public static let hardMinimumBatteryFloor = 5

    public let batteryFloor: Int
    public let allowLidClosedOnBattery: Bool
    public let offlineGrace: Duration

    public init(batteryFloor: Int = 10,
                allowLidClosedOnBattery: Bool = false,
                offlineGrace: Duration = .seconds(300)) {
        self.batteryFloor = max(batteryFloor, Self.hardMinimumBatteryFloor)
        self.allowLidClosedOnBattery = allowLidClosedOnBattery
        self.offlineGrace = offlineGrace
    }
}

/// Everything the policy needs to know, gathered by the guards.
public struct PolicyInput: Equatable, Sendable {
    public let battery: BatteryStatus?
    public let thermal: ThermalLevel
    public let activeSessions: Int
    public let offlineFor: Duration
    public let lidClosed: Bool
    public let settings: PolicySettings
    /// The user chose "Pause" in the menu: behave like a normal Mac.
    public let paused: Bool

    public init(battery: BatteryStatus?, thermal: ThermalLevel, activeSessions: Int,
                offlineFor: Duration, lidClosed: Bool, settings: PolicySettings, paused: Bool = false) {
        self.battery = battery
        self.thermal = thermal
        self.activeSessions = activeSessions
        self.offlineFor = offlineFor
        self.lidClosed = lidClosed
        self.settings = settings
        self.paused = paused
    }
}

public enum SleepReason: Equatable, Sendable {
    case batteryLow
    case tooHot
    case idle
    case offline
    case lidClosedOnBattery
    case paused
}

public enum PolicyDecision: Equatable, Sendable {
    case stayAwake
    case allowSleep(SleepReason)
}

public enum Policy {
    /// Pure function: same input, same decision. Safety checks come first.
    public static func decide(_ input: PolicyInput) -> PolicyDecision {
        let s = input.settings

        if input.paused {
            return .allowSleep(.paused)
        }
        if let battery = input.battery, battery.onBattery, battery.percent <= s.batteryFloor {
            return .allowSleep(.batteryLow)
        }
        if input.thermal >= .serious {
            return .allowSleep(.tooHot)
        }
        if input.activeSessions <= 0 {
            return .allowSleep(.idle)
        }
        if input.offlineFor >= s.offlineGrace {
            return .allowSleep(.offline)
        }
        if input.lidClosed, let battery = input.battery, battery.onBattery, !s.allowLidClosedOnBattery {
            return .allowSleep(.lidClosedOnBattery)
        }
        return .stayAwake
    }
}
