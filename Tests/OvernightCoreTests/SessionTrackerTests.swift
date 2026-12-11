import Testing
@testable import OvernightCore

@Suite("Session tracker")
struct SessionTrackerTests {

    private let t0 = ContinuousClock.now

    private func at(_ seconds: Int) -> ContinuousClock.Instant {
        t0.advanced(by: .seconds(seconds))
    }

    private func event(_ kind: HookEventKind, _ session: String = "s1",
                       cwd: String? = nil, tool: String? = nil, background: Int? = nil) -> HookEvent {
        HookEvent(kind: kind, sessionID: session, cwd: cwd, permissionMode: nil,
                  toolName: tool, command: nil, filePath: nil, durationMs: nil,
                  source: nil, reason: nil, toolInputJSON: nil, lastMessage: nil,
                  message: nil, notificationType: nil, backgroundTaskCount: background)
    }

    // MARK: - Lifecycle

    @Test("A new tracker has no sessions")
    func empty() {
        let tracker = SessionTracker()
        #expect(tracker.sessions.isEmpty)
        #expect(tracker.workingCount == 0)
    }

    @Test("SessionStart creates an idle session that does not keep the Mac awake")
    func sessionStartIsIdle() {
        var tracker = SessionTracker()
        tracker.record(event(.sessionStart), at: at(0))
        #expect(tracker.sessions["s1"]?.state == .idle)
        #expect(tracker.workingCount == 0)
    }

    @Test("Prompt or tool use marks the session working", arguments: [
        HookEventKind.userPromptSubmit, .preToolUse, .postToolUse,
    ])
    func workingEvents(kind: HookEventKind) {
        var tracker = SessionTracker()
        tracker.record(event(.sessionStart), at: at(0))
        tracker.record(event(kind), at: at(1))
        #expect(tracker.sessions["s1"]?.state == .working)
        #expect(tracker.workingCount == 1)
    }

    @Test("Stop returns the session to idle but keeps tracking it")
    func stopMakesIdle() {
        var tracker = SessionTracker()
        tracker.record(event(.userPromptSubmit), at: at(0))
        tracker.record(event(.stop), at: at(5))
        #expect(tracker.sessions["s1"]?.state == .idle)
        #expect(tracker.workingCount == 0)
    }

    @Test("Notification means waiting for the user, which still counts as working")
    func notificationWaits() {
        var tracker = SessionTracker()
        tracker.record(event(.preToolUse), at: at(0))
        tracker.record(event(.notification), at: at(1))
        #expect(tracker.sessions["s1"]?.state == .waitingForUser)
        #expect(tracker.workingCount == 1)
    }

    @Test("A permission request waits for the user, keeps the Mac awake, and is not a tool use")
    func permissionRequestWaits() {
        var tracker = SessionTracker()
        tracker.record(event(.preToolUse, tool: "Bash"), at: at(0))
        tracker.record(event(.permissionRequest, tool: "Bash"), at: at(1))
        #expect(tracker.sessions["s1"]?.state == .waitingForUser)
        #expect(tracker.workingCount == 1)
        #expect(tracker.sessions["s1"]?.toolUseCount == 1)
    }

    @Test("Stop with background tasks still running keeps the Mac awake")
    func stopWithBackgroundWork() {
        var tracker = SessionTracker()
        tracker.record(event(.userPromptSubmit), at: at(0))
        tracker.record(event(.stop, background: 1), at: at(1))
        #expect(tracker.sessions["s1"]?.state == .backgroundWork)
        #expect(tracker.workingCount == 1)
        // Claude picks up the result, then really finishes.
        tracker.record(event(.preToolUse, tool: "Write"), at: at(100))
        #expect(tracker.sessions["s1"]?.state == .working)
        tracker.record(event(.stop, background: 0), at: at(101))
        #expect(tracker.sessions["s1"]?.state == .idle)
        #expect(tracker.workingCount == 0)
    }

    @Test("Stop without the background field (older Claude Code) means idle")
    func stopWithoutField() {
        var tracker = SessionTracker()
        tracker.record(event(.userPromptSubmit), at: at(0))
        tracker.record(event(.stop), at: at(1))
        #expect(tracker.sessions["s1"]?.state == .idle)
    }

    @Test("Quiet background work is given longer before it counts as crashed")
    func backgroundStaleness() {
        var tracker = SessionTracker()
        tracker.record(event(.stop, "bg", background: 1), at: at(0))
        tracker.record(event(.userPromptSubmit, "fg"), at: at(0))
        let thirtyMin = 30 * 60
        #expect(tracker.pruneStale(now: at(thirtyMin)) == ["fg"])
        #expect(tracker.sessions["bg"] != nil)
        #expect(tracker.pruneStale(now: at(Int(SessionTracker.backgroundStaleAfter.components.seconds) - 1)) == [])
        #expect(tracker.pruneStale(now: at(Int(SessionTracker.backgroundStaleAfter.components.seconds))) == ["bg"])
    }

    @Test("Tool use after waiting resumes working")
    func resumeAfterWaiting() {
        var tracker = SessionTracker()
        tracker.record(event(.notification), at: at(0))
        tracker.record(event(.postToolUse), at: at(1))
        #expect(tracker.sessions["s1"]?.state == .working)
    }

    @Test("SessionEnd removes the session")
    func sessionEndRemoves() {
        var tracker = SessionTracker()
        tracker.record(event(.preToolUse), at: at(0))
        tracker.record(event(.sessionEnd), at: at(1))
        #expect(tracker.sessions["s1"] == nil)
        #expect(tracker.workingCount == 0)
    }

    @Test("SessionEnd for an unknown session is a harmless no-op")
    func sessionEndUnknown() {
        var tracker = SessionTracker()
        tracker.record(event(.sessionEnd, "ghost"), at: at(0))
        #expect(tracker.sessions.isEmpty)
    }

    // MARK: - Joining mid-session

    @Test("Tool use from a session we never saw start is tracked (app restarted mid-run)")
    func unknownSessionMidRun() {
        var tracker = SessionTracker()
        tracker.record(event(.preToolUse, "late"), at: at(0))
        #expect(tracker.sessions["late"]?.state == .working)
        #expect(tracker.workingCount == 1)
    }

    @Test("Unknown future events refresh a session without changing its state")
    func unknownEventKeepsState() {
        var tracker = SessionTracker()
        tracker.record(event(.preToolUse), at: at(0))
        tracker.record(event(.other("FutureEvent")), at: at(10))
        #expect(tracker.sessions["s1"]?.state == .working)
        #expect(tracker.sessions["s1"]?.lastSeen == at(10))
    }

    @Test("Unknown future event from a new session creates an idle session")
    func unknownEventNewSession() {
        var tracker = SessionTracker()
        tracker.record(event(.other("FutureEvent"), "new"), at: at(0))
        #expect(tracker.sessions["new"]?.state == .idle)
    }

    // MARK: - Multiple sessions

    @Test("Sessions are independent")
    func multipleSessions() {
        var tracker = SessionTracker()
        tracker.record(event(.preToolUse, "a"), at: at(0))
        tracker.record(event(.preToolUse, "b"), at: at(0))
        #expect(tracker.workingCount == 2)

        tracker.record(event(.sessionEnd, "a"), at: at(1))
        #expect(tracker.workingCount == 1)
        #expect(tracker.sessions["b"]?.state == .working)
    }

    // MARK: - Details

    @Test("Timestamps: startedAt is the first event, lastSeen the latest")
    func timestamps() {
        var tracker = SessionTracker()
        tracker.record(event(.sessionStart), at: at(0))
        tracker.record(event(.preToolUse), at: at(30))
        #expect(tracker.sessions["s1"]?.startedAt == at(0))
        #expect(tracker.sessions["s1"]?.lastSeen == at(30))
    }

    @Test("An out-of-order older event never moves lastSeen backwards")
    func outOfOrder() {
        var tracker = SessionTracker()
        tracker.record(event(.preToolUse), at: at(30))
        tracker.record(event(.postToolUse), at: at(10))
        #expect(tracker.sessions["s1"]?.lastSeen == at(30))
    }

    @Test("The project folder is remembered from the first event that has one")
    func cwdRemembered() {
        var tracker = SessionTracker()
        tracker.record(event(.sessionStart), at: at(0))
        tracker.record(event(.preToolUse, cwd: "/Users/me/app"), at: at(1))
        tracker.record(event(.postToolUse, cwd: "/Users/me/app/sub"), at: at(2))
        #expect(tracker.sessions["s1"]?.cwd == "/Users/me/app")
    }

    @Test("Tool uses are counted on PreToolUse only")
    func toolUseCount() {
        var tracker = SessionTracker()
        tracker.record(event(.preToolUse, tool: "Bash"), at: at(0))
        tracker.record(event(.postToolUse, tool: "Bash"), at: at(1))
        tracker.record(event(.preToolUse, tool: "Edit"), at: at(2))
        #expect(tracker.sessions["s1"]?.toolUseCount == 2)
        #expect(tracker.sessions["s1"]?.lastToolName == "Edit")
    }

    // MARK: - Stale sessions (crash without SessionEnd)

    @Test("Sessions silent for the stale timeout are removed and reported")
    func pruneStale() {
        var tracker = SessionTracker(staleAfter: .seconds(600))
        tracker.record(event(.preToolUse, "crashed"), at: at(0))
        tracker.record(event(.preToolUse, "alive"), at: at(500))

        let removed = tracker.pruneStale(now: at(600))

        #expect(removed == ["crashed"])
        #expect(tracker.sessions["crashed"] == nil)
        #expect(tracker.sessions["alive"] != nil)
        #expect(tracker.workingCount == 1)
    }

    @Test("A session one second short of the timeout is kept")
    func pruneBoundary() {
        var tracker = SessionTracker(staleAfter: .seconds(600))
        tracker.record(event(.preToolUse), at: at(0))
        #expect(tracker.pruneStale(now: at(599)).isEmpty)
        #expect(tracker.sessions["s1"] != nil)
    }

    @Test("Pruned IDs are returned in a stable, sorted order")
    func pruneSorted() {
        var tracker = SessionTracker(staleAfter: .seconds(10))
        for id in ["c", "a", "b"] { tracker.record(event(.preToolUse, id), at: at(0)) }
        #expect(tracker.pruneStale(now: at(100)) == ["a", "b", "c"])
    }
}
