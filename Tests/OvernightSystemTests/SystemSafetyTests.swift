import Foundation
import Testing
import OvernightCore
@testable import OvernightSystem

@Suite("Power source parsing")
struct PowerSourceTests {

    private func battery(_ current: Any?, _ max: Any? = 100, state: Any? = "AC Power",
                         type: Any? = "InternalBattery") -> [String: Any] {
        var d: [String: Any] = [:]
        d["Type"] = type; d["Current Capacity"] = current; d["Max Capacity"] = max; d["Power Source State"] = state
        return d
    }

    @Test("Laptop on the charger")
    func onAC() {
        #expect(PowerSources.battery(from: [battery(80)]) == BatteryStatus(percent: 80, onBattery: false))
    }

    @Test("Laptop on battery")
    func onBattery() {
        #expect(PowerSources.battery(from: [battery(42, state: "Battery Power")]) == BatteryStatus(percent: 42, onBattery: true))
    }

    @Test("Capacity is turned into a percentage when max isn't 100")
    func scaled() {
        #expect(PowerSources.battery(from: [battery(2500, 5000)])?.percent == 50)
    }

    @Test("No internal battery (desktop, or only a UPS) → nil")
    func desktop() {
        #expect(PowerSources.battery(from: []) == nil)
        #expect(PowerSources.battery(from: [battery(90, type: "UPS")]) == nil)
    }

    @Test("A battery we can't read is treated as empty, on battery (fail-safe: allow sleep)")
    func unreadable() {
        let broken: [[String: Any]] = [
            ["Type": "InternalBattery"],
            battery("lots"),
            battery(50, 0),
        ]
        for description in broken {
            #expect(PowerSources.battery(from: [description]) == BatteryStatus(percent: 0, onBattery: true),
                    "\(description)")
        }
    }

    @Test("Unknown power state counts as on battery")
    func unknownState() {
        #expect(PowerSources.battery(from: [battery(70, state: nil)])?.onBattery == true)
    }

    @Test("Percent is kept within 0…100")
    func clamped() {
        #expect(PowerSources.battery(from: [battery(120)])?.percent == 100)
        #expect(PowerSources.battery(from: [battery(-5)])?.percent == 0)
    }

    @Test("Thermal states map one-to-one")
    func thermal() {
        #expect(SystemSafety.level(.nominal) == .nominal)
        #expect(SystemSafety.level(.fair) == .fair)
        #expect(SystemSafety.level(.serious) == .serious)
        #expect(SystemSafety.level(.critical) == .critical)
    }
}

@Suite("Integration: this Mac's real battery and heat")
struct RealSafetyTests {

    @Test("Reads a sensible battery and heat level, matching `pmset -g batt`")
    func real() throws {
        let safety = SystemSafety.read()
        let batt = try ProcessRunner().run("/usr/bin/pmset", ["-g", "batt"], timeout: .seconds(5)).stdout
        if batt.contains("InternalBattery") {
            let battery = try #require(safety.battery)
            #expect((0...100).contains(battery.percent))
            #expect(battery.onBattery == batt.contains("'Battery Power'"))
        } else {
            #expect(safety.battery == nil)
        }
        #expect(safety.thermal < .critical, "if this fails, your Mac really is critically hot")
    }
}
