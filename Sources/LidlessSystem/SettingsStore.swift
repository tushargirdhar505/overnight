import Foundation
import LidlessCore

/// Keeps the Settings window's values in UserDefaults (as one JSON value).
public struct SettingsStore: @unchecked Sendable {
    public static let key = "settings"
    /// Before the Settings window, the menu had only this toggle.
    public static let legacyLidClosedKey = "allowLidClosedOnBattery"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> LidlessSettings {
        if let data = defaults.data(forKey: Self.key) { return LidlessSettings.load(data) }
        var s = LidlessSettings()
        s.allowLidClosedOnBattery = defaults.bool(forKey: Self.legacyLidClosedKey)
        return s
    }

    public func save(_ settings: LidlessSettings) {
        defaults.set(settings.clamped().encoded(), forKey: Self.key)
    }
}
