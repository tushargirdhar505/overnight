import Foundation

public enum StuckAlert: Equatable, Sendable {
    /// A working agent sent nothing for a long time: probably a hung command.
    case stalled(sessionID: String, folder: String?, minutes: Int, lastCommand: String?)
    /// The same shell command over and over: probably a failing test it can't fix.
    case looping(sessionID: String, folder: String?, command: String, times: Int)
}

/// Notices agents that look stuck. It only warns; it never stops anything.
/// (The session tracker separately treats 30 minutes of silence as a crash.)
public struct StuckDetector: Sendable {
    public static let stallAfter: Duration = .seconds(15 * 60)
    public static let loopThreshold = 5

    private struct State: Sendable {
        var lastCommand: String?
        var repeated: String?
        var count = 0
        var loopReported = false
        /// The session's `lastSeen` when its stall was reported, so each stall is reported once.
        var stallReportedFor: ContinuousClock.Instant?
    }

    private var states: [String: State] = [:]

    public var stallAfter: Duration
    public var loopThreshold: Int

    public init(stallAfter: Duration = StuckDetector.stallAfter, loopThreshold: Int = StuckDetector.loopThreshold) {
        self.stallAfter = stallAfter
        self.loopThreshold = loopThreshold
    }

    /// Call for every hook event. Returns a loop alert the moment a command hits the threshold.
    public mutating func record(_ event: HookEvent, at time: ContinuousClock.Instant) -> StuckAlert? {
        switch event.kind {
        case .sessionEnd:
            states[event.sessionID] = nil
            return nil
        case .userPromptSubmit:
            states[event.sessionID, default: State()].repeated = nil
            states[event.sessionID, default: State()].count = 0
            return nil
        case .preToolUse where event.toolName == "Bash":
            guard let command = event.command else { return nil }
            var state = states[event.sessionID] ?? State()
            state.lastCommand = command
            if command == state.repeated {
                state.count += 1
            } else {
                state = State(lastCommand: command, repeated: command, count: 1, loopReported: false,
                              stallReportedFor: state.stallReportedFor)
            }
            var alert: StuckAlert?
            if state.count >= loopThreshold, !state.loopReported {
                state.loopReported = true
                alert = .looping(sessionID: event.sessionID, folder: Self.folder(event.cwd),
                                 command: command, times: state.count)
            }
            states[event.sessionID] = state
            return alert
        default:
            return nil
        }
    }

    /// Call every few seconds with the tracker's sessions. Returns new stalls, by session id.
    public mutating func check(sessions: [TrackedSession], at time: ContinuousClock.Instant) -> [StuckAlert] {
        var alerts: [StuckAlert] = []
        for session in sessions.sorted(by: { $0.id < $1.id }) where session.state == .working {
            guard time - session.lastSeen >= stallAfter,
                  states[session.id]?.stallReportedFor != session.lastSeen else { continue }
            states[session.id, default: State()].stallReportedFor = session.lastSeen
            alerts.append(.stalled(sessionID: session.id, folder: Self.folder(session.cwd),
                                   minutes: Int(stallAfter.components.seconds / 60),
                                   lastCommand: states[session.id]?.lastCommand))
        }
        return alerts
    }

    public static func folder(_ cwd: String?) -> String? {
        cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
    }
}
