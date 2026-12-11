import Foundation
import OvernightCore

/// Keeps the Settings window's values in UserDefaults (as one JSON value).
public struct SettingsStore: @unchecked Sendable {
    public static let key = "settings"
    /// Before the Settings window, the menu had only this toggle.
    public static let legacyLidClosedKey = "allowLidClosedOnBattery"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> OvernightSettings {
        if let data = defaults.data(forKey: Self.key) { return OvernightSettings.load(data) }
        var s = OvernightSettings()
        s.allowLidClosedOnBattery = defaults.bool(forKey: Self.legacyLidClosedKey)
        return s
    }

    public func save(_ settings: OvernightSettings) {
        defaults.set(settings.clamped().encoded(), forKey: Self.key)
    }
}
