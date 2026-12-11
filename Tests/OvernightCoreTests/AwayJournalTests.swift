import Foundation
import Testing
@testable import OvernightCore

@Suite("Offline tracker")
struct OfflineTrackerTests {
    private let t0 = ContinuousClock.now
    private func at(_ s: Int) -> ContinuousClock.Instant { t0.advanced(by: .seconds(s)) }

    @Test("Going offline and coming back reports how long, and whether the lid was closed")
    func dropAndReturn() {
        var o = OfflineTracker()
        #expect(o.update(online: true, lidClosed: true, at: at(0)) == nil)
        #expect(o.update(online: false, lidClosed: true, at: at(10)) == .wentOffline)
        #expect(o.update(online: false, lidClosed: true, at: at(20)) == nil)
        #expect(o.update(online: true, lidClosed: false, at: at(190)) == .cameBack(after: .seconds(180), lidClosed: true))
    }

    @Test("Blips under 30 seconds come back silently")
    func blips() {
        var o = OfflineTracker()
        _ = o.update(online: false, lidClosed: false, at: at(0))
        #expect(o.update(online: true, lidClosed: false, at: at(29)) == .cameBackQuickly)
    }

    @Test("The lid counts as closed if it was closed at any point while offline")
    func lidDuringDrop() {
        var o = OfflineTracker()
        _ = o.update(online: false, lidClosed: false, at: at(0))
        _ = o.update(online: false, lidClosed: true, at: at(30))
        #expect(o.update(online: true, lidClosed: false, at: at(60)) == .cameBack(after: .seconds(60), lidClosed: true))
    }
}

extension OfflineTrackerTests {
    @Test("Opening the lid before the network returns still counts as 'lid closed'")
    func lidOpenedBeforeReturn() {
        var o = OfflineTracker()
        _ = o.update(online: false, lidClosed: true, at: at(0))
        _ = o.update(online: false, lidClosed: false, at: at(30))
        #expect(o.update(online: true, lidClosed: false, at: at(60)) == .cameBack(after: .seconds(60), lidClosed: true))
    }
}

@Suite("Away journal")
struct AwayJournalTests {
    private let t0 = ContinuousClock.now
    private func at(_ s: Int) -> ContinuousClock.Instant { t0.advanced(by: .seconds(s)) }
    private let minute = 60

    private func event(_ name: String, session: String = "s1", folder: String = "app", extra: String = "") -> HookEvent {
        try! HookEvent.parse(Data(#"{"session_id":"\#(session)","hook_event_name":"\#(name)","cwd":"/Users/me/\#(folder)"\#(extra)}"#.utf8))
    }
    private func toolUse(_ session: String = "s1", folder: String = "app") -> HookEvent {
        event("PreToolUse", session: session, folder: folder, extra: #","tool_name":"Bash","tool_input":{"command":"ls"}"#)
    }

    /// Away from 0 to 40 min, with some activity.
    private func journal() -> AwayJournal {
        var j = AwayJournal()
        _ = j.update(away: true, at: at(0))
        return j
    }

    @Test("Coming back after 30+ minutes with something to tell gives a report")
    func report() throws {
        var j = journal()
        j.record(event("UserPromptSubmit"), at: at(1 * minute))
        for i in 0..<3 { j.record(toolUse(), at: at(2 * minute + i)) }
        j.record(event("Stop"), at: at(21 * minute))
        let maybe = j.update(away: false, at: at(40 * minute))
        let report = try #require(maybe)
        #expect(report.awayFor == .seconds(40 * 60))
        #expect(report.sessions == [AwayReport.Session(folder: "app", toolUses: 3, activeFor: .seconds(20 * 60), finished: true)])
    }

    @Test("Short absences and quiet absences give no report")
    func noReport() {
        var short = journal()
        short.record(toolUse(), at: at(1))
        #expect(short.update(away: false, at: at(29 * minute)) == nil)

        var quiet = journal()
        #expect(quiet.update(away: false, at: at(60 * minute)) == nil)
    }

    @Test("Nothing is recorded while you're at the Mac")
    func onlyWhileAway() {
        var j = AwayJournal()
        j.record(toolUse(), at: at(0))
        _ = j.update(away: true, at: at(1))
        j.record(toolUse(), at: at(2))
        let report = j.update(away: false, at: at(40 * minute))
        #expect(report?.sessions.first?.toolUses == 1)
    }

    @Test("Each away period starts fresh")
    func fresh() {
        var j = journal()
        j.record(toolUse(), at: at(1))
        _ = j.update(away: false, at: at(40 * minute))
        _ = j.update(away: true, at: at(41 * minute))
        j.recordApproval(.allow)
        let second = j.update(away: false, at: at(80 * minute))
        #expect(second?.sessions.isEmpty == true)
        #expect(second?.approvals == AwayReport.Approvals(allowed: 1, denied: 0, expired: 0))
    }

    @Test("Approvals, stuck warnings, sleeps and network drops are counted")
    func counts() throws {
        var j = journal()
        j.recordApproval(.allow)
        j.recordApproval(.allow)
        j.recordApproval(.deny)
        j.recordApproval(nil)
        j.recordStuck()
        j.recordSleep(.batteryLow)
        j.recordSleep(.batteryLow)
        j.recordSleep(.tooHot)
        j.recordOffline(.seconds(90))
        j.recordOffline(.seconds(30))
        let maybe = j.update(away: false, at: at(40 * minute))
        let r = try #require(maybe)
        #expect(r.approvals == AwayReport.Approvals(allowed: 2, denied: 1, expired: 1))
        #expect(r.stuckWarnings == 1)
        #expect(r.sleeps == [.batteryLow, .tooHot], "each reason once, in order")
        #expect(r.offline == AwayReport.Offline(times: 2, total: .seconds(120)))
    }

    @Test("Sessions are listed in the order they started; unfinished ones say so")
    func sessionOrder() throws {
        var j = journal()
        j.record(toolUse("b", folder: "beta"), at: at(5))
        j.record(toolUse("a", folder: "alpha"), at: at(9))
        j.record(event("Stop", session: "b", folder: "beta"), at: at(10))
        let maybe = j.update(away: false, at: at(40 * minute))
        let r = try #require(maybe)
        #expect(r.sessions.map(\.folder) == ["beta", "alpha"])
        #expect(r.sessions.map(\.finished) == [true, false])
    }

    @Test("A stop that leaves background work running is not 'finished'")
    func backgroundStop() throws {
        var j = journal()
        j.record(toolUse(), at: at(1))
        j.record(event("Stop", extra: #","background_tasks":[{"id":"t"}]"#), at: at(2))
        let maybe = j.update(away: false, at: at(40 * minute))
        let r = try #require(maybe)
        #expect(r.sessions.first?.finished == false)
    }
}
