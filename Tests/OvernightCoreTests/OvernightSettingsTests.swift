import Foundation
import Testing
@testable import OvernightCore

@Suite("Settings")
struct OvernightSettingsTests {
    @Test("Defaults match today's built-in values")
    func defaults() {
        let s = OvernightSettings()
        #expect(s.batteryFloor == 10)
        #expect(s.allowLidClosedOnBattery == false)
        #expect(s.offlineGraceMinutes == 5)
        #expect(s.phoneAfterIdleMinutes == 2)
        #expect(s.stallMinutes == 15)
        #expect(s.loopRepeats == 5)
        #expect(s.awayReportMinutes == 30)
        #expect(s.policy == PolicySettings())
    }

    @Test("Values outside the allowed ranges are pulled back in")
    func clamped() {
        var s = OvernightSettings()
        s.batteryFloor = 1; s.offlineGraceMinutes = 0; s.phoneAfterIdleMinutes = 999
        s.stallMinutes = 1; s.loopRepeats = 1000; s.awayReportMinutes = -5
        let c = s.clamped()
        #expect(c.batteryFloor == OvernightSettings.batteryFloorRange.lowerBound)
        #expect(c.offlineGraceMinutes == OvernightSettings.offlineGraceRange.lowerBound)
        #expect(c.phoneAfterIdleMinutes == OvernightSettings.phoneAfterIdleRange.upperBound)
        #expect(c.stallMinutes == OvernightSettings.stallRange.lowerBound)
        #expect(c.loopRepeats == OvernightSettings.loopRange.upperBound)
        #expect(c.awayReportMinutes == OvernightSettings.awayReportRange.lowerBound)
        #expect(OvernightSettings.batteryFloorRange.lowerBound >= PolicySettings.hardMinimumBatteryFloor)
    }

    @Test("The policy part carries battery, lid and offline settings")
    func policy() {
        var s = OvernightSettings()
        s.batteryFloor = 25; s.allowLidClosedOnBattery = true; s.offlineGraceMinutes = 10
        #expect(s.policy == PolicySettings(batteryFloor: 25, allowLidClosedOnBattery: true, offlineGrace: .seconds(600)))
        #expect(s.stallAfter == .seconds(15 * 60))
        #expect(s.awayReportAfter == .seconds(30 * 60))
        #expect(s.awayAfterIdleSeconds == 120)
    }

    @Test("Saved settings load back the same")
    func roundTrip() {
        var s = OvernightSettings()
        s.batteryFloor = 20; s.allowLidClosedOnBattery = true; s.offlineGraceMinutes = 9
        s.phoneAfterIdleMinutes = 7; s.stallMinutes = 40; s.loopRepeats = 8; s.awayReportMinutes = 90
        #expect(OvernightSettings.load(s.encoded()) == s)
    }

    @Test("Missing keys get defaults, out-of-range values are clamped, garbage gives defaults")
    func tolerantLoading() {
        let partial = OvernightSettings.load(Data(#"{"stallMinutes":45,"loopRepeats":0}"#.utf8))
        #expect(partial.stallMinutes == 45)
        #expect(partial.loopRepeats == OvernightSettings.loopRange.lowerBound)
        #expect(partial.awayReportMinutes == 30)
        #expect(OvernightSettings.load(Data("not json".utf8)) == OvernightSettings())
        #expect(OvernightSettings.load(nil) == OvernightSettings())
    }
}

@Suite("Configurable thresholds")
struct ConfigurableThresholdTests {
    private let t0 = ContinuousClock.now
    private func ev(_ json: String) -> HookEvent { try! HookEvent.parse(Data(json.utf8)) }
    private func bash(_ c: String) -> HookEvent {
        ev(#"{"session_id":"s1","hook_event_name":"PreToolUse","cwd":"/a/app","tool_name":"Bash","tool_input":{"command":"\#(c)"}}"#)
    }

    @Test("The loop threshold can be changed")
    func loop() {
        var d = StuckDetector(stallAfter: .seconds(60), loopThreshold: 3)
        #expect(d.record(bash("x"), at: t0) == nil)
        #expect(d.record(bash("x"), at: t0) == nil)
        #expect(d.record(bash("x"), at: t0) != nil)
    }

    @Test("The stall time can be changed and is reported in minutes")
    func stall() {
        var tracker = SessionTracker()
        var d = StuckDetector(stallAfter: .seconds(5 * 60), loopThreshold: 5)
        let prompt = ev(#"{"session_id":"s1","hook_event_name":"UserPromptSubmit","cwd":"/a/app"}"#)
        tracker.record(prompt, at: t0); _ = d.record(prompt, at: t0)
        #expect(d.check(sessions: Array(tracker.sessions.values), at: t0.advanced(by: .seconds(4 * 60))).isEmpty)
        let alerts = d.check(sessions: Array(tracker.sessions.values), at: t0.advanced(by: .seconds(5 * 60)))
        #expect(alerts == [.stalled(sessionID: "s1", folder: "app", minutes: 5, lastCommand: nil)])
    }

    @Test("The away-report time can be changed")
    func awayReport() {
        var j = AwayJournal(minimumAway: .seconds(10 * 60))
        _ = j.update(away: true, at: t0)
        j.recordSleep(.batteryLow)
        #expect(j.update(away: false, at: t0.advanced(by: .seconds(10 * 60))) != nil)
    }

    @Test("The idle time before the phone takes over can be changed")
    func idle() {
        #expect(!ApprovalRoute.isAway(lidClosed: false, idleSeconds: 200, screenLocked: false, awayAfterIdleSeconds: 300))
        #expect(ApprovalRoute.isAway(lidClosed: false, idleSeconds: 300, screenLocked: false, awayAfterIdleSeconds: 300))
        #expect(ApprovalRoute.decide(toolName: "Bash", phonePaired: true, enabled: true, lidClosed: false,
                                     idleSeconds: 200, screenLocked: false, awayAfterIdleSeconds: 180) == .phone)
    }
}
