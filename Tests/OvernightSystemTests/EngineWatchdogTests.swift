import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

@Suite("App engine watchdogs")
struct EngineWatchdogTests {
    final class Rig: @unchecked Sendable {
        let helper = FakeMessenger()
        let alerts = FakeAlerts()
        let readings = Locked(Readings(battery: BatteryStatus(percent: 80, onBattery: false), thermal: .nominal,
                                       lidClosed: true, online: true))
        let engine: AppEngine

        init() {
            let world = helper.world, readings = self.readings
            engine = AppEngine(helper: helper, alerts: alerts, now: { world.now }, read: { readings.get() })
        }

        func event(_ name: String, session: String = "s1", extra: String = "") async {
            _ = await engine.handle(BridgeRequest(id: "r", payload:
                #"{"session_id":"\#(session)","hook_event_name":"\#(name)","cwd":"/Users/me/app"\#(extra)}"#))
        }
        func bash(_ command: String) async {
            await event("PreToolUse", extra: #","tool_name":"Bash","tool_input":{"command":"\#(command)"}"#)
        }
        func lid(_ closed: Bool) { readings.update { $0.lidClosed = closed; $0.idleSeconds = 0 } }

        /// Fake time in 5 s steps, ticking like the app's timer.
        func run(for duration: Duration) async {
            for _ in 0..<Int(duration.components.seconds / 5) {
                helper.world.advance(.seconds(5))
                helper.service.tick()
                _ = await engine.tick()
            }
        }
    }

    // MARK: - Stuck

    @Test("Away, a stalled agent sends one warning with its last command")
    func stallAway() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")
        await rig.bash("npm test")
        await rig.run(for: .seconds(15 * 60))
        #expect(rig.alerts.titles == ["⚠️ app: no progress for 15 min"])
        #expect(rig.alerts.sent.first?.body.contains("npm test") == true)
        await rig.run(for: .seconds(5 * 60))
        #expect(rig.alerts.titles.count == 1)
    }

    @Test("At the Mac, stalls and loops send nothing")
    func stuckAtMac() async {
        let rig = Rig()
        rig.lid(false)
        await rig.event("UserPromptSubmit")
        for _ in 0..<5 { await rig.bash("npm test") }
        await rig.run(for: .seconds(16 * 60))
        #expect(rig.alerts.sent.isEmpty)
    }

    @Test("Away, the same command five times sends a loop warning")
    func loopAway() async {
        let rig = Rig()
        for _ in 0..<5 { await rig.bash("npm test") }
        #expect(rig.alerts.titles == ["🔁 app seems stuck in a loop"])
    }

    // MARK: - Offline

    @Test("A long drop with the lid closed is reported when the network is back")
    func offlineReported() async {
        let rig = Rig()
        _ = await rig.engine.tick()
        rig.readings.update { $0.online = false }
        await rig.run(for: .seconds(180))
        #expect(rig.alerts.sent.isEmpty, "can't send while offline")
        rig.readings.update { $0.online = true }
        await rig.run(for: .seconds(5))
        #expect(rig.alerts.sent == [Alerts.backOnline(after: .seconds(180), lidClosed: true)])
    }

    @Test("Short drops, and drops while you're at the Mac, send nothing")
    func offlineQuiet() async {
        let rig = Rig()
        rig.readings.update { $0.online = false }
        await rig.run(for: .seconds(20))
        rig.readings.update { $0.online = true }
        await rig.run(for: .seconds(5))

        rig.lid(false)
        rig.readings.update { $0.online = false }
        await rig.run(for: .seconds(120))
        rig.readings.update { $0.online = true }
        await rig.run(for: .seconds(5))
        #expect(rig.alerts.sent.isEmpty)
    }

    // MARK: - Away report

    @Test("Coming back after 40 minutes sends the report and shows it in the menu")
    func awayReport() async throws {
        let rig = Rig()
        _ = await rig.engine.tick()
        await rig.event("UserPromptSubmit")
        await rig.bash("swift build")
        await rig.run(for: .seconds(10 * 60))
        await rig.event("Stop")
        await rig.run(for: .seconds(30 * 60))
        rig.lid(false)
        await rig.run(for: .seconds(5))
        let alert = try #require(rig.alerts.sent.last)
        #expect(alert.title.hasPrefix("🌅 While you were away (40 min"))
        #expect(alert.body.contains("• app: finished · 1 tool"))
        let report = try #require(await rig.engine.snapshot.awayReport)
        #expect(report.sessions.count == 1)
        await rig.engine.dismissAwayReport()
        #expect(await rig.engine.snapshot.awayReport == nil)
    }

    @Test("Why the Mac slept early while agents worked goes in the report")
    func sleepReasonInReport() async throws {
        let rig = Rig()
        _ = await rig.engine.tick()
        await rig.event("UserPromptSubmit")
        rig.readings.update { $0.battery = BatteryStatus(percent: 8, onBattery: true) }
        await rig.run(for: .seconds(35 * 60))
        rig.readings.update { $0.battery = BatteryStatus(percent: 50, onBattery: false) }
        rig.lid(false)
        await rig.run(for: .seconds(5))
        let report = try #require(await rig.engine.snapshot.awayReport)
        #expect(report.sleeps.contains(.batteryLow))
    }

    @Test("Network drops while you were away go in the report")
    func dropsInReport() async throws {
        let rig = Rig()
        _ = await rig.engine.tick()
        rig.readings.update { $0.online = false }
        await rig.run(for: .seconds(120))
        rig.readings.update { $0.online = true }
        await rig.run(for: .seconds(35 * 60))
        rig.lid(false)
        await rig.run(for: .seconds(5))
        let report = try #require(await rig.engine.snapshot.awayReport)
        #expect(report.offline.times == 1)
        #expect(report.offline.total >= .seconds(120))
    }

    // MARK: - Settings

    @Test("A shorter stall time from Settings is used")
    func settingsStall() async {
        let rig = Rig()
        var s = OvernightSettings(); s.stallMinutes = 5
        await rig.engine.apply(s)
        await rig.event("UserPromptSubmit")
        await rig.run(for: .seconds(5 * 60))
        #expect(rig.alerts.titles == ["⚠️ app: no progress for 5 min"])
    }

    @Test("A lower loop count from Settings is used, and changing it keeps the count so far")
    func settingsLoop() async {
        let rig = Rig()
        await rig.bash("npm test")
        var s = OvernightSettings(); s.loopRepeats = 3
        await rig.engine.apply(s)
        await rig.bash("npm test")
        #expect(rig.alerts.sent.isEmpty)
        await rig.bash("npm test")
        #expect(rig.alerts.titles == ["🔁 app seems stuck in a loop"])
    }

    @Test("A shorter away-report time from Settings is used")
    func settingsAwayReport() async {
        let rig = Rig()
        var s = OvernightSettings(); s.awayReportMinutes = 10
        await rig.engine.apply(s)
        await rig.event("UserPromptSubmit")
        await rig.run(for: .seconds(10 * 60))
        rig.lid(false)
        await rig.run(for: .seconds(5))
        #expect(await rig.engine.snapshot.awayReport != nil)
    }

    @Test("The idle time before 'away' comes from Settings")
    func settingsIdle() async {
        let rig = Rig()
        var s = OvernightSettings(); s.phoneAfterIdleMinutes = 5
        await rig.engine.apply(s)
        rig.readings.update { $0.lidClosed = false; $0.idleSeconds = 200 }
        _ = await rig.engine.tick()
        #expect(await rig.engine.snapshot.readings.userAway == false)
        rig.readings.update { $0.idleSeconds = 300 }
        _ = await rig.engine.tick()
        #expect(await rig.engine.snapshot.readings.userAway == true)
    }

    @Test("Battery and offline limits from Settings reach the sleep policy")
    func settingsPolicy() async {
        let rig = Rig()
        var s = OvernightSettings(); s.batteryFloor = 30; s.allowLidClosedOnBattery = true
        await rig.engine.apply(s)
        await rig.event("UserPromptSubmit")
        rig.readings.update { $0.battery = BatteryStatus(percent: 25, onBattery: true) }
        _ = await rig.engine.tick()
        #expect(await rig.engine.snapshot.settings == s.policy)
        #expect(await rig.engine.snapshot.decision == .allowSleep(.batteryLow))
    }

    // MARK: - Finished

    @Test("'Finished' needs the lid closed or the screen locked; idle at the desk isn't enough")
    func finishedStrict() async {
        let rig = Rig()
        rig.lid(false)
        rig.readings.update { $0.idleSeconds = 600 }
        await rig.event("Stop", extra: #","last_assistant_message":"done""#)
        #expect(rig.alerts.sent.isEmpty)
        rig.readings.update { $0.screenLocked = true }
        await rig.event("Stop", extra: #","last_assistant_message":"done""#)
        #expect(rig.alerts.titles == ["✅ app finished"])
        await rig.event("Stop", session: "c1", extra: #","overnight_agent":"codex""#)
        #expect(rig.alerts.titles.last == "✅ Codex · app finished")
    }
}
