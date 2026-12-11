import Foundation
import Testing
import OvernightCore

/// Raw hook JSON → HookEvent.parse → SessionTracker → Policy.decide.
/// Uses only the public API, the way the app will.
@Suite("Integration: hook events drive the sleep decision")
struct SessionFlowTests {

    private let t0 = ContinuousClock.now
    private let pluggedIn = BatteryStatus(percent: 80, onBattery: false)

    /// Feeds one raw payload and returns the decision right after it.
    private func feed(_ json: String, at seconds: Int,
                      into tracker: inout SessionTracker,
                      battery: BatteryStatus? = nil) throws -> PolicyDecision {
        let event = try HookEvent.parse(Data(json.utf8))
        tracker.record(event, at: t0.advanced(by: .seconds(seconds)))
        return decide(tracker, battery: battery ?? pluggedIn)
    }

    private func decide(_ tracker: SessionTracker, battery: BatteryStatus) -> PolicyDecision {
        Policy.decide(PolicyInput(
            battery: battery, thermal: .nominal, activeSessions: tracker.workingCount,
            offlineFor: .zero, lidClosed: true, settings: PolicySettings()
        ))
    }

    @Test("A full Claude Code turn: sleep allowed → awake while working → sleep allowed")
    func fullTurn() throws {
        var tracker = SessionTracker()
        let s = #""session_id":"abc","cwd":"/Users/me/app","permission_mode":"default""#

        #expect(try feed(#"{\#(s),"hook_event_name":"SessionStart","source":"startup"}"#,
                         at: 0, into: &tracker) == .allowSleep(.idle))
        #expect(try feed(#"{\#(s),"hook_event_name":"UserPromptSubmit","prompt":"run the tests"}"#,
                         at: 5, into: &tracker) == .stayAwake)
        #expect(try feed(#"{\#(s),"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"npm test"}}"#,
                         at: 6, into: &tracker) == .stayAwake)
        #expect(try feed(#"{\#(s),"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"npm test"},"duration_ms":41000}"#,
                         at: 47, into: &tracker) == .stayAwake)
        #expect(try feed(#"{\#(s),"hook_event_name":"Stop"}"#,
                         at: 50, into: &tracker) == .allowSleep(.idle))
        #expect(try feed(#"{\#(s),"hook_event_name":"SessionEnd","reason":"exit"}"#,
                         at: 60, into: &tracker) == .allowSleep(.idle))

        #expect(tracker.sessions.isEmpty)
    }

    @Test("Two agents: the Mac stays awake until the last one finishes")
    func twoAgents() throws {
        var tracker = SessionTracker()

        _ = try feed(#"{"session_id":"claude","hook_event_name":"PreToolUse","tool_name":"Bash"}"#, at: 0, into: &tracker)
        _ = try feed(#"{"session_id":"codex","hook_event_name":"PreToolUse","tool_name":"Bash"}"#, at: 1, into: &tracker)

        #expect(try feed(#"{"session_id":"claude","hook_event_name":"Stop"}"#,
                         at: 10, into: &tracker) == .stayAwake)
        #expect(try feed(#"{"session_id":"codex","hook_event_name":"Stop"}"#,
                         at: 20, into: &tracker) == .allowSleep(.idle))
    }

    @Test("Agent crashes without SessionEnd: pruning lets the Mac sleep")
    func crashThenPrune() throws {
        var tracker = SessionTracker(staleAfter: .seconds(1800))
        #expect(try feed(#"{"session_id":"x","hook_event_name":"PreToolUse","tool_name":"Bash"}"#,
                         at: 0, into: &tracker) == .stayAwake)

        // No more events... ever. 30 minutes later the periodic check runs.
        let removed = tracker.pruneStale(now: t0.advanced(by: .seconds(1800)))

        #expect(removed == ["x"])
        #expect(decide(tracker, battery: pluggedIn) == .allowSleep(.idle))
    }

    @Test("Battery drains mid-run: safety wins even though the agent is still working")
    func batteryDrainsMidRun() throws {
        var tracker = SessionTracker()
        let settings = PolicySettings(allowLidClosedOnBattery: true)
        _ = try feed(#"{"session_id":"x","hook_event_name":"PreToolUse","tool_name":"Bash"}"#, at: 0, into: &tracker)

        func decideOnBattery(_ percent: Int) -> PolicyDecision {
            Policy.decide(PolicyInput(
                battery: BatteryStatus(percent: percent, onBattery: true), thermal: .nominal,
                activeSessions: tracker.workingCount, offlineFor: .zero, lidClosed: true, settings: settings
            ))
        }

        #expect(decideOnBattery(50) == .stayAwake)
        #expect(decideOnBattery(11) == .stayAwake)
        #expect(decideOnBattery(10) == .allowSleep(.batteryLow))
    }

    @Test("Malformed payloads are rejected and leave tracking untouched")
    func malformedDoesNotCorruptState() throws {
        var tracker = SessionTracker()
        _ = try feed(#"{"session_id":"x","hook_event_name":"PreToolUse"}"#, at: 0, into: &tracker)

        for bad in ["", "garbage", #"{"hook_event_name":"Stop"}"#, "[]"] {
            #expect(throws: HookEventParseError.self) {
                try feed(bad, at: 1, into: &tracker)
            }
        }
        #expect(tracker.workingCount == 1)
        #expect(tracker.sessions["x"]?.state == .working)
    }
}
