import Foundation

/// Everything the user can change in the Settings window. Saved as JSON; loading is
/// forgiving (missing keys get defaults, out-of-range values are clamped).
public struct OvernightSettings: Codable, Equatable, Sendable {
    public static let batteryFloorRange = 5...50
    public static let offlineGraceRange = 1...30
    public static let phoneAfterIdleRange = 1...30
    public static let stallRange = 5...120
    public static let loopRange = 3...20
    public static let awayReportRange = 10...240

    /// Let the Mac sleep at or below this battery charge (percent).
    public var batteryFloor = 10
    public var allowLidClosedOnBattery = false
    /// Let the Mac sleep after this long offline (minutes).
    public var offlineGraceMinutes = 5
    /// At the desk but idle this long (minutes): approvals go to the phone.
    public var phoneAfterIdleMinutes = 2
    /// A working agent silent this long (minutes) is reported as stuck.
    public var stallMinutes = 15
    /// The same shell command this many times in a row is reported as a loop.
    public var loopRepeats = 5
    /// Away at least this long (minutes) gets a "While you were away" report.
    public var awayReportMinutes = 30

    public init() {}

    public func clamped() -> OvernightSettings {
        var s = self
        s.batteryFloor = Self.clamp(batteryFloor, Self.batteryFloorRange)
        s.offlineGraceMinutes = Self.clamp(offlineGraceMinutes, Self.offlineGraceRange)
        s.phoneAfterIdleMinutes = Self.clamp(phoneAfterIdleMinutes, Self.phoneAfterIdleRange)
        s.stallMinutes = Self.clamp(stallMinutes, Self.stallRange)
        s.loopRepeats = Self.clamp(loopRepeats, Self.loopRange)
        s.awayReportMinutes = Self.clamp(awayReportMinutes, Self.awayReportRange)
        return s
    }

    private static func clamp(_ value: Int, _ range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    // MARK: - Derived values

    public var policy: PolicySettings {
        PolicySettings(batteryFloor: batteryFloor, allowLidClosedOnBattery: allowLidClosedOnBattery,
                       offlineGrace: .seconds(offlineGraceMinutes * 60))
    }
    public var stallAfter: Duration { .seconds(stallMinutes * 60) }
    public var awayReportAfter: Duration { .seconds(awayReportMinutes * 60) }
    public var awayAfterIdleSeconds: Double { Double(phoneAfterIdleMinutes * 60) }

    // MARK: - Saving

    private enum Key: String, CodingKey {
        case batteryFloor, allowLidClosedOnBattery, offlineGraceMinutes, phoneAfterIdleMinutes,
             stallMinutes, loopRepeats, awayReportMinutes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        var s = OvernightSettings()
        func int(_ key: Key, _ value: inout Int) { if let v = try? c.decodeIfPresent(Int.self, forKey: key) { value = v } }
        int(.batteryFloor, &s.batteryFloor)
        if let v = try? c.decodeIfPresent(Bool.self, forKey: .allowLidClosedOnBattery) { s.allowLidClosedOnBattery = v }
        int(.offlineGraceMinutes, &s.offlineGraceMinutes)
        int(.phoneAfterIdleMinutes, &s.phoneAfterIdleMinutes)
        int(.stallMinutes, &s.stallMinutes)
        int(.loopRepeats, &s.loopRepeats)
        int(.awayReportMinutes, &s.awayReportMinutes)
        self = s.clamped()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(batteryFloor, forKey: .batteryFloor)
        try c.encode(allowLidClosedOnBattery, forKey: .allowLidClosedOnBattery)
        try c.encode(offlineGraceMinutes, forKey: .offlineGraceMinutes)
        try c.encode(phoneAfterIdleMinutes, forKey: .phoneAfterIdleMinutes)
        try c.encode(stallMinutes, forKey: .stallMinutes)
        try c.encode(loopRepeats, forKey: .loopRepeats)
        try c.encode(awayReportMinutes, forKey: .awayReportMinutes)
    }

    public func encoded() -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(self)) ?? Data()
    }

    public static func load(_ data: Data?) -> OvernightSettings {
        guard let data, let s = try? JSONDecoder().decode(OvernightSettings.self, from: data) else { return OvernightSettings() }
        return s
    }
}
