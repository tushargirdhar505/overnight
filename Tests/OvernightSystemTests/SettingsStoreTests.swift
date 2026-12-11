import Foundation
import Testing
import OvernightCore
@testable import OvernightSystem

@Suite("Settings store")
struct SettingsStoreTests {
    private func fresh() -> UserDefaults {
        let name = "overnight-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    @Test("Nothing saved gives defaults")
    func empty() {
        #expect(SettingsStore(defaults: fresh()).load() == OvernightSettings())
    }

    @Test("Saved settings load back")
    func roundTrip() {
        let d = fresh()
        var s = OvernightSettings(); s.stallMinutes = 20; s.batteryFloor = 15
        SettingsStore(defaults: d).save(s)
        #expect(SettingsStore(defaults: d).load() == s)
    }

    @Test("The old menu toggle for lid closed on battery is carried over")
    func legacy() {
        let d = fresh()
        d.set(true, forKey: SettingsStore.legacyLidClosedKey)
        #expect(SettingsStore(defaults: d).load().allowLidClosedOnBattery == true)
    }

    @Test("Once saved, the new settings win over the old toggle")
    func newWins() {
        let d = fresh()
        d.set(true, forKey: SettingsStore.legacyLidClosedKey)
        SettingsStore(defaults: d).save(OvernightSettings())
        #expect(SettingsStore(defaults: d).load().allowLidClosedOnBattery == false)
    }
}
