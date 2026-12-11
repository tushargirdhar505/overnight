import Foundation
import Testing
@testable import OvernightCore

@Suite("Stuck detector")
struct StuckDetectorTests {
    private let t0 = ContinuousClock.now
    private func at(_ s: Int) -> ContinuousClock.Instant { t0.advanced(by: .seconds(s)) }
    private let minute = 60

    private func event(_ json: String) -> HookEvent {
        try! HookEvent.parse(Data(json.utf8))
    }
    private func bash(_ command: String, session: String = "s1") -> HookEvent {
        event(#"{"session_id":"\#(session)","hook_event_name":"PreToolUse","cwd":"/Users/me/app","tool_name":"Bash","tool_input":{"command":"\#(command)"}}"#)
    }
    private func tool(_ name: String, session: String = "s1") -> HookEvent {
        event(#"{"session_id":"\#(session)","hook_event_name":"PreToolUse","cwd":"/Users/me/app","tool_name":"\#(name)","tool_input":{"file_path":"/a"}}"#)
    }
    private func simple(_ name: String, session: String = "s1") -> HookEvent {
        event(#"{"session_id":"\#(session)","hook_event_name":"\#(name)","cwd":"/Users/me/app"}"#)
    }

    /// Feeds events to both the tracker (for session state) and the detector.
    private struct Rig {
        var tracker = SessionTracker()
        var detector = StuckDetector()
        mutating func record(_ e: HookEvent, at time: ContinuousClock.Instant) -> StuckAlert? {
            tracker.record(e, at: time)
            return detector.record(e, at: time)
        }
        mutating func check(at time: ContinuousClock.Instant) -> [StuckAlert] {
            detector.check(sessions: Array(tracker.sessions.values), at: time)
        }
    }

    // MARK: - Stalls

    @Test("A working agent with no events for 15 minutes is reported once, with its last command")
    func stall() {
        var rig = Rig()
        _ = rig.record(simple("UserPromptSubmit"), at: at(0))
        _ = rig.record(bash("npm test"), at: at(10))
        #expect(rig.check(at: at(10 + 15 * minute - 1)).isEmpty)
        #expect(rig.check(at: at(10 + 15 * minute)) == [
            .stalled(sessionID: "s1", folder: "app", minutes: 15, lastCommand: "npm test"),
        ])
        #expect(rig.check(at: at(10 + 20 * minute)).isEmpty, "only once per stall")
    }

    @Test("New activity ends a stall, and a later stall is reported again")
    func stallAgain() {
        var rig = Rig()
        _ = rig.record(bash("a"), at: at(0))
        #expect(rig.check(at: at(15 * minute)).count == 1)
        _ = rig.record(bash("b"), at: at(16 * minute))
        #expect(rig.check(at: at(30 * minute)).isEmpty)
        #expect(rig.check(at: at(31 * minute)) == [.stalled(sessionID: "s1", folder: "app", minutes: 15, lastCommand: "b")])
    }

    @Test("Idle, waiting-for-you and background sessions are never 'stuck'")
    func quietIsFine() {
        var rig = Rig()
        _ = rig.record(simple("Stop", session: "idle"), at: at(0))
        _ = rig.record(simple("Notification", session: "waiting"), at: at(0))
        _ = rig.record(event(#"{"session_id":"bg","hook_event_name":"Stop","background_tasks":[{"id":"t"}]}"#), at: at(0))
        #expect(rig.check(at: at(60 * minute)).isEmpty)
    }

    @Test("A stall with no command yet still reports")
    func stallWithoutCommand() {
        var rig = Rig()
        _ = rig.record(simple("UserPromptSubmit"), at: at(0))
        #expect(rig.check(at: at(15 * minute)) == [.stalled(sessionID: "s1", folder: "app", minutes: 15, lastCommand: nil)])
    }

    // MARK: - Loops

    @Test("The same command five times in a row is reported once")
    func loop() {
        var rig = Rig()
        for i in 0..<4 { #expect(rig.record(bash("npm test"), at: at(i)) == nil) }
        #expect(rig.record(bash("npm test"), at: at(4))
                == .looping(sessionID: "s1", folder: "app", command: "npm test", times: 5))
        #expect(rig.record(bash("npm test"), at: at(5)) == nil, "not again for the same run")
    }

    @Test("Other tools in between don't break the run, a different command does")
    func loopRun() {
        var rig = Rig()
        for i in 0..<3 { _ = rig.record(bash("npm test"), at: at(i)) }
        _ = rig.record(tool("Edit"), at: at(3))
        _ = rig.record(simple("PostToolUse"), at: at(4))
        #expect(rig.record(bash("npm test"), at: at(5)) == nil)
        #expect(rig.record(bash("npm test"), at: at(6)) != nil)

        var other = Rig()
        for i in 0..<4 { _ = other.record(bash("npm test"), at: at(i)) }
        _ = other.record(bash("git status"), at: at(4))
        #expect(other.record(bash("npm test"), at: at(5)) == nil)
    }

    @Test("Each session has its own count")
    func loopPerSession() {
        var rig = Rig()
        for i in 0..<4 {
            _ = rig.record(bash("make", session: "a"), at: at(i))
            _ = rig.record(bash("make", session: "b"), at: at(i))
        }
        #expect(rig.record(bash("make", session: "a"), at: at(5)) != nil)
    }

    @Test("A new prompt starts counting again")
    func loopResetByPrompt() {
        var rig = Rig()
        for i in 0..<4 { _ = rig.record(bash("npm test"), at: at(i)) }
        _ = rig.record(simple("UserPromptSubmit"), at: at(4))
        #expect(rig.record(bash("npm test"), at: at(5)) == nil)
    }

    @Test("After a new prompt, the same loop is reported again")
    func loopAgainAfterPrompt() {
        var rig = Rig()
        for i in 0..<5 { _ = rig.record(bash("npm test"), at: at(i)) }
        _ = rig.record(simple("UserPromptSubmit"), at: at(5))
        for i in 6..<10 { #expect(rig.record(bash("npm test"), at: at(i)) == nil) }
        #expect(rig.record(bash("npm test"), at: at(10)) != nil)
    }

    @Test("Only shell commands count, even if another tool's input has a command")
    func onlyBash() {
        var rig = Rig()
        let monitor = event(#"{"session_id":"s1","hook_event_name":"PreToolUse","cwd":"/a","tool_name":"Monitor","tool_input":{"command":"tail -f log"}}"#)
        for i in 0..<6 { #expect(rig.record(monitor, at: at(i)) == nil) }
    }

    @Test("Ending a session forgets it")
    func sessionEnd() {
        var rig = Rig()
        for i in 0..<4 { _ = rig.record(bash("x"), at: at(i)) }
        _ = rig.record(simple("SessionEnd"), at: at(4))
        #expect(rig.record(bash("x"), at: at(5)) == nil)
    }
}
