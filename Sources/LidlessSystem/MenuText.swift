import Foundation
import LidlessCore

/// The menu bar icon's state. The view maps these to SF Symbols.
public enum MenuIcon: Equatable, Sendable {
    case awake, asleep, warning, paused

    public var symbolName: String {
        switch self {
        case .awake: "sun.max.fill"
        case .asleep: "moon.zzz"
        case .warning: "exclamationmark.triangle.fill"
        case .paused: "pause.circle"
        }
    }
}

/// Every word the menu shows, from a snapshot. Pure, so it is unit-tested.
public enum MenuText {

    public static func icon(_ s: EngineSnapshot) -> MenuIcon {
        if s.paused || s.decision == .allowSleep(.paused) { return .paused }
        guard s.decision == .stayAwake else { return .asleep }
        switch s.helper {
        case .unreachable, .refused: return .warning
        case .ok, .unknown: return .awake
        }
    }

    public static func headline(_ s: EngineSnapshot) -> String {
        if s.paused || s.decision == .allowSleep(.paused) { return "Paused · your Mac sleeps normally" }
        switch s.decision {
        case .stayAwake:
            switch s.helper {
            case .ok(sleepDisabled: true):
                let n = s.sessions.filter { $0.state.keepsMacAwake }.count
                return "Keeping your Mac awake · \(n) agent\(n == 1 ? "" : "s") active"
            case .unreachable:
                return "Can't reach the Lidless helper · your Mac may sleep"
            case .refused(let reason):
                return "Helper refused (\(refusal(reason))) · your Mac may sleep"
            case .unknown, .ok(sleepDisabled: false):
                return "Starting…"
            }
        case .allowSleep(let reason):
            return "Your Mac sleeps normally · " + describe(reason, s)
        }
    }

    public static func sessionLine(_ session: TrackedSession) -> String {
        let name = session.cwd.map { ($0 as NSString).lastPathComponent }
            ?? "session " + String(session.id.prefix(8))
        var parts = [name]
        switch session.state {
        case .working:
            parts.append("working")
            if let tool = session.lastToolName { parts.append(tool) }
            if session.toolUseCount > 0 {
                parts.append("\(session.toolUseCount) tool\(session.toolUseCount == 1 ? "" : "s")")
            }
        case .waitingForUser: parts.append("waiting for you")
        case .backgroundWork: parts.append("running in the background")
        case .idle: parts.append("idle")
        }
        return parts.joined(separator: " · ")
    }

    /// The reply to /status on the phone.
    public static func phoneStatus(_ s: EngineSnapshot) -> String {
        let sessions = s.sessions.isEmpty ? ["No agents running"] : s.sessions.map(sessionLine)
        return ([headline(s), ""] + sessions + ["", powerLine(s.readings)]).joined(separator: "\n")
    }

    public static func powerLine(_ r: Readings) -> String {
        let battery = r.battery.map { "Battery \($0.percent)% · " + ($0.onBattery ? "on battery" : "charger") }
            ?? "No battery"
        return battery + " · heat " + heat(r.thermal)
    }

    public static func helperLine(_ link: HelperLink) -> String {
        switch link {
        case .unknown: "Helper: checking…"
        case .ok(sleepDisabled: true): "Helper: sleep off"
        case .ok(sleepDisabled: false): "Helper: sleep normal"
        case .refused(let reason): "Helper: refused (\(refusal(reason)))"
        case .unreachable: "Helper: not reachable"
        }
    }

    // MARK: - Words

    private static func describe(_ reason: SleepReason, _ s: EngineSnapshot) -> String {
        switch reason {
        case .idle: "no agents working"
        case .batteryLow: "battery at \(s.readings.battery?.percent ?? 0)%"
        case .tooHot: "Mac is too hot"
        case .offline: "offline for \(s.offlineFor.components.seconds / 60) min"
        case .lidClosedOnBattery: "lid closed on battery"
        case .paused: "paused"
        }
    }

    private static func refusal(_ reason: RefusalReason) -> String {
        switch reason {
        case .batteryLow: "battery too low"
        case .tooHot: "Mac too hot"
        }
    }

    private static func heat(_ level: ThermalLevel) -> String {
        switch level {
        case .nominal: "normal"
        case .fair: "warm"
        case .serious: "high"
        case .critical: "critical"
        }
    }
}
