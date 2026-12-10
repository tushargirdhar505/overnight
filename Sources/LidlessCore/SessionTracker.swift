/// What an agent session is doing right now.
public enum SessionState: Equatable, Sendable {
    /// Open, but the agent finished its turn (or hasn't started). Does not keep the Mac awake.
    case idle
    /// The agent is running prompts or tools.
    case working
    /// The agent asked for the user's attention (e.g. a permission prompt). Still keeps the Mac awake.
    case waitingForUser
    /// The turn ended, but a background command or subagent is still running and Claude
    /// will pick up its result. Keeps the Mac awake.
    case backgroundWork

    public var keepsMacAwake: Bool { self != .idle }
}

public struct TrackedSession: Equatable, Sendable {
    public let id: String
    public internal(set) var state: SessionState
    public internal(set) var cwd: String?
    public let startedAt: ContinuousClock.Instant
    public internal(set) var lastSeen: ContinuousClock.Instant
    public internal(set) var toolUseCount: Int
    public internal(set) var lastToolName: String?
    public internal(set) var agent: AgentKind = .claude
    /// Folder name, with "Codex · " for Codex sessions.
    public var label: String? { agent.label(cwd: cwd) }

    public init(id: String, state: SessionState, cwd: String?, startedAt: ContinuousClock.Instant,
                lastSeen: ContinuousClock.Instant, toolUseCount: Int, lastToolName: String?) {
        self.id = id
        self.state = state
        self.cwd = cwd
        self.startedAt = startedAt
        self.lastSeen = lastSeen
        self.toolUseCount = toolUseCount
        self.lastToolName = lastToolName
    }
}

/// Tracks agent sessions from hook events. A value type: the app wraps it in an actor.
/// Time is always passed in, so tests never wait on a real clock.
public struct SessionTracker: Sendable {
    public let staleAfter: Duration
    /// Background work (a long build, a subagent) can be quiet for a long time.
    public static let backgroundStaleAfter: Duration = .seconds(2 * 60 * 60)
    public private(set) var sessions: [String: TrackedSession] = [:]

    public init(staleAfter: Duration = .seconds(30 * 60)) {
        self.staleAfter = staleAfter
    }

    /// Sessions that should keep the Mac awake.
    public var workingCount: Int {
        sessions.values.filter { $0.state.keepsMacAwake }.count
    }

    public mutating func record(_ event: HookEvent, at time: ContinuousClock.Instant) {
        if event.kind == .sessionEnd {
            sessions[event.sessionID] = nil
            return
        }

        var session = sessions[event.sessionID] ?? TrackedSession(
            id: event.sessionID, state: .idle, cwd: nil,
            startedAt: time, lastSeen: time, toolUseCount: 0, lastToolName: nil
        )

        session.lastSeen = max(session.lastSeen, time)
        if session.cwd == nil { session.cwd = event.cwd }
        if let next = Self.nextState(for: event) { session.state = next }
        if event.kind == .preToolUse {
            session.toolUseCount += 1
            session.lastToolName = event.toolName ?? session.lastToolName
        }

        session.agent = event.agent
        sessions[event.sessionID] = session
    }

    /// Removes sessions with no events for `staleAfter` (crashed without SessionEnd).
    /// Returns the removed IDs, sorted.
    @discardableResult
    public mutating func pruneStale(now: ContinuousClock.Instant) -> [String] {
        let stale = sessions.values
            .filter { now - $0.lastSeen >= ($0.state == .backgroundWork ? Self.backgroundStaleAfter : staleAfter) }
            .map(\.id)
            .sorted()
        for id in stale { sessions[id] = nil }
        return stale
    }

    /// `nil` means "leave the state unchanged".
    private static func nextState(for event: HookEvent) -> SessionState? {
        switch event.kind {
        case .stop: (event.backgroundTaskCount ?? 0) > 0 ? .backgroundWork : .idle
        case .sessionStart: .idle
        case .userPromptSubmit, .preToolUse, .postToolUse: .working
        case .notification, .permissionRequest: .waitingForUser
        case .sessionEnd, .other: nil
        }
    }
}
