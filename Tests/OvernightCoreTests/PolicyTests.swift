import Testing
@testable import OvernightCore

@Suite("Policy engine")
struct PolicyTests {

    /// A healthy baseline: one agent running, plugged in, cool, online, lid closed.
    private func input(
        battery: BatteryStatus? = BatteryStatus(percent: 80, onBattery: false),
        thermal: ThermalLevel = .nominal,
        activeSessions: Int = 1,
        offlineFor: Duration = .zero,
        lidClosed: Bool = true,
        settings: PolicySettings = PolicySettings()
    ) -> PolicyInput {
        PolicyInput(battery: battery, thermal: thermal, activeSessions: activeSessions,
                    offlineFor: offlineFor, lidClosed: lidClosed, settings: settings)
    }

    // MARK: - Happy path

    @Test("Agent running, plugged in, cool, online → stay awake")
    func healthy() {
        #expect(Policy.decide(input()) == .stayAwake)
    }

    @Test("Desktop Mac without a battery → stay awake")
    func noBattery() {
        #expect(Policy.decide(input(battery: nil)) == .stayAwake)
    }

    // MARK: - Idle

    @Test("No active sessions → allow sleep (idle)")
    func idle() {
        #expect(Policy.decide(input(activeSessions: 0)) == .allowSleep(.idle))
    }

    // MARK: - Battery

    @Test("On battery at or below the floor → allow sleep", arguments: [10, 9, 1, 0])
    func batteryAtOrBelowFloor(percent: Int) {
        let i = input(battery: BatteryStatus(percent: percent, onBattery: true),
                      lidClosed: false)
        #expect(Policy.decide(i) == .allowSleep(.batteryLow))
    }

    @Test("On battery just above the floor, lid open → stay awake")
    func batteryAboveFloor() {
        let i = input(battery: BatteryStatus(percent: 11, onBattery: true), lidClosed: false)
        #expect(Policy.decide(i) == .stayAwake)
    }

    @Test("Low percentage while plugged in is fine")
    func lowButCharging() {
        let i = input(battery: BatteryStatus(percent: 3, onBattery: false))
        #expect(Policy.decide(i) == .stayAwake)
    }

    @Test("Floor can never be configured below the hard minimum")
    func hardMinimumFloor() {
        let settings = PolicySettings(batteryFloor: 0, allowLidClosedOnBattery: true)
        let i = input(battery: BatteryStatus(percent: PolicySettings.hardMinimumBatteryFloor, onBattery: true),
                      settings: settings)
        #expect(Policy.decide(i) == .allowSleep(.batteryLow))
    }

    @Test("A higher configured floor is respected")
    func customFloor() {
        let settings = PolicySettings(batteryFloor: 30, allowLidClosedOnBattery: true)
        let i = input(battery: BatteryStatus(percent: 25, onBattery: true), settings: settings)
        #expect(Policy.decide(i) == .allowSleep(.batteryLow))
    }

    // MARK: - Thermal

    @Test("Serious or critical heat → allow sleep", arguments: [ThermalLevel.serious, .critical])
    func tooHot(level: ThermalLevel) {
        #expect(Policy.decide(input(thermal: level)) == .allowSleep(.tooHot))
    }

    @Test("Fair heat is tolerated")
    func fairHeat() {
        #expect(Policy.decide(input(thermal: .fair)) == .stayAwake)
    }

    // MARK: - Offline

    @Test("Briefly offline (under grace period) → stay awake")
    func brieflyOffline() {
        #expect(Policy.decide(input(offlineFor: .seconds(299))) == .stayAwake)
    }

    @Test("Offline for the grace period or longer → allow sleep")
    func longOffline() {
        #expect(Policy.decide(input(offlineFor: .seconds(300))) == .allowSleep(.offline))
    }

    // MARK: - Lid closed on battery

    @Test("Lid closed on battery is off by default")
    func lidClosedOnBatteryDefault() {
        let i = input(battery: BatteryStatus(percent: 90, onBattery: true), lidClosed: true)
        #expect(Policy.decide(i) == .allowSleep(.lidClosedOnBattery))
    }

    @Test("Lid closed on battery when the user opted in → stay awake")
    func lidClosedOnBatteryOptIn() {
        let settings = PolicySettings(allowLidClosedOnBattery: true)
        let i = input(battery: BatteryStatus(percent: 90, onBattery: true),
                      lidClosed: true, settings: settings)
        #expect(Policy.decide(i) == .stayAwake)
    }

    @Test("Lid open on battery is normal laptop use → stay awake")
    func lidOpenOnBattery() {
        let i = input(battery: BatteryStatus(percent: 90, onBattery: true), lidClosed: false)
        #expect(Policy.decide(i) == .stayAwake)
    }

    // MARK: - Priority (safety first)

    @Test("Battery low beats everything else")
    func batteryBeatsHeat() {
        let i = input(battery: BatteryStatus(percent: 2, onBattery: true), thermal: .critical,
                      activeSessions: 0, offlineFor: .seconds(9999))
        #expect(Policy.decide(i) == .allowSleep(.batteryLow))
    }

    @Test("Heat beats idle and offline")
    func heatBeatsIdle() {
        let i = input(thermal: .serious, activeSessions: 0, offlineFor: .seconds(9999))
        #expect(Policy.decide(i) == .allowSleep(.tooHot))
    }

    @Test("Thermal levels are ordered from cool to hot")
    func thermalOrdering() {
        #expect(ThermalLevel.nominal < .fair)
        #expect(ThermalLevel.fair < .serious)
        #expect(ThermalLevel.serious < .critical)
    }

    @Test("Paused: always let the Mac sleep, even with agents working")
    func paused() {
        let input = PolicyInput(battery: nil, thermal: .nominal, activeSessions: 3, offlineFor: .zero,
                                lidClosed: false, settings: PolicySettings(), paused: true)
        #expect(Policy.decide(input) == .allowSleep(.paused))
    }

    @Test("Not paused by default")
    func notPausedByDefault() {
        let input = PolicyInput(battery: nil, thermal: .nominal, activeSessions: 1, offlineFor: .zero,
                                lidClosed: false, settings: PolicySettings())
        #expect(!input.paused)
        #expect(Policy.decide(input) == .stayAwake)
    }
}
