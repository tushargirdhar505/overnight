import Foundation
import IOKit.ps
import OvernightCore

/// Turns IOKit power-source descriptions into a `BatteryStatus`. Pure, so it is unit-tested.
public enum PowerSources {
    /// nil = no internal battery (desktop Mac). A battery that exists but can't be read
    /// is reported as empty and on battery: when unsure, let the Mac sleep.
    public static func battery(from descriptions: [[String: Any]]) -> BatteryStatus? {
        guard let source = descriptions.first(where: { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType })
        else { return nil }

        guard let current = source[kIOPSCurrentCapacityKey] as? Int,
              let max = source[kIOPSMaxCapacityKey] as? Int, max > 0
        else { return BatteryStatus(percent: 0, onBattery: true) }

        let percent = min(100, Swift.max(0, Int((Double(current) * 100 / Double(max)).rounded())))
        let onAC = source[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        return BatteryStatus(percent: percent, onBattery: !onAC)
    }
}

/// What the root helper reads for itself: battery (IOKit) and heat (ProcessInfo).
public enum SystemSafety {
    public static func read() -> HelperSafety {
        HelperSafety(battery: PowerSources.battery(from: currentDescriptions()),
                     thermal: level(ProcessInfo.processInfo.thermalState))
    }

    public static func level(_ state: ProcessInfo.ThermalState) -> ThermalLevel {
        switch state {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .critical   // a new, unknown state: assume the worst
        }
    }

    private static func currentDescriptions() -> [[String: Any]] {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return [] }
        return list.compactMap {
            IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
        }
    }
}
