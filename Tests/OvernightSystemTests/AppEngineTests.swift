import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

@Suite("App engine")
struct AppEngineTests {

    /// Engine + a real HelperService behind a fake messenger + adjustable readings.
    final class Rig: @unchecked Sendable {
        let helper = FakeMessenger()
        let readings = Locked(Readings(battery: BatteryStatus(percent: 80, onBattery: false),
                                       thermal: .nominal, lidClosed: false, online: true))
        let changes = Locked(0)
        let engine: AppEngine

        init(settings: PolicySettings = PolicySettings()) {
            let world = helper.world, readings = self.readings, changes = self.changes
            engine = AppEngine(helper: helper, settings: settings,
                               now: { world.now }, read: { readings.get() },
                               onChange: { _ in changes.update { $0 += 1 } })
        }

        var sleepDisabled: Bool { helper.control.calls.last == true }

        func event(_ name: String, session: String = "s1", extra: String = "") async {
            await engine.receive(#"{"session_id":"\#(session)","hook_event_name":"\#(name)","cwd":"/Users/me/\#(session)"\#(extra)}"#)
        }

        /// Advance fake time in 5 s steps, ticking like the app's timer.
        func run(for duration: Duration) async {
            for _ in 0..<Int(duration.components.seconds / 5) {
                helper.world.advance(.seconds(5))
                helper.service.tick()
                _ = await engine.tick()
            }
        }
    }

    @Test("No agents → the Mac may sleep (and the helper is told once, on launch)")
    func idle() async {
        let rig = Rig()
        let snap = await rig.engine.tick()
        #expect(snap.decision == .allowSleep(.idle))
        #expect(rig.helper.sent.get() == [.allowSleep])
        _ = await rig.engine.tick()
        #expect(rig.helper.sent.get() == [.allowSleep])
    }

    @Test("A prompt keeps the Mac awake before the hook even returns")
    func promptKeepsAwake() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")
        #expect(rig.sleepDisabled, "no waiting for the next timer tick")
        #expect(await rig.engine.snapshot.decision == .stayAwake)
    }

    @Test("Agent stops → sleep allowed at once")
    func stopAllowsSleep() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")
        await rig.event("Stop")
        #expect(!rig.sleepDisabled)
        #expect(await rig.engine.snapshot.decision == .allowSleep(.idle))
    }

    @Test("An hour-long agent run (a tool call every 5 min) renews the lease without flapping")
    func longRun() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")
        for _ in 0..<12 {
            await rig.run(for: .seconds(300))
            await rig.event("PreToolUse", extra: #","tool_name":"Bash""#)
        }
        #expect(rig.sleepDisabled)
        #expect(rig.helper.control.calls == [false, true])
    }

    @Test("Bad payloads are ignored")
    func badPayload() async {
        let rig = Rig()
        await rig.engine.receive("garbage")
        await rig.engine.receive(#"{"hook_event_name":"Stop"}"#)
        #expect(await rig.engine.snapshot.sessions.isEmpty)
    }

    @Test("Bridge handler: records, updates, answers 'no opinion' with the same id")
    func bridgeHandler() async {
        let rig = Rig()
        let request = BridgeRequest(id: "abc", payload: #"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash"}"#)
        let response = await rig.engine.handle(request)
        #expect(response.id == "abc")
        #expect(response.decision == .none)
        #expect(rig.sleepDisabled)
    }

    @Test("Safety beats agents: low battery, heat, offline, lid closed on battery")
    func safety() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")

        rig.readings.set(Readings(battery: BatteryStatus(percent: 8, onBattery: true), thermal: .nominal, lidClosed: false, online: true))
        #expect(await rig.engine.tick().decision == .allowSleep(.batteryLow))

        rig.readings.set(Readings(battery: nil, thermal: .serious, lidClosed: false, online: true))
        #expect(await rig.engine.tick().decision == .allowSleep(.tooHot))

        rig.readings.set(Readings(battery: BatteryStatus(percent: 80, onBattery: true), thermal: .nominal, lidClosed: true, online: true))
        #expect(await rig.engine.tick().decision == .allowSleep(.lidClosedOnBattery))

        rig.readings.set(Readings(battery: nil, thermal: .nominal, lidClosed: false, online: true))
        #expect(await rig.engine.tick().decision == .stayAwake)
        #expect(rig.sleepDisabled)
    }

    @Test("Lid closed on battery is allowed when the setting says so")
    func lidSetting() async {
        let rig = Rig(settings: PolicySettings(allowLidClosedOnBattery: true))
        rig.readings.set(Readings(battery: BatteryStatus(percent: 80, onBattery: true), thermal: .nominal, lidClosed: true, online: true))
        await rig.event("UserPromptSubmit")
        #expect(await rig.engine.snapshot.decision == .stayAwake)
    }

    @Test("Offline: tolerated for 5 minutes, then the Mac may sleep; back online resets it")
    func offline() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")
        rig.readings.set(Readings(battery: nil, thermal: .nominal, lidClosed: false, online: false))
        await rig.run(for: .seconds(295))
        #expect(await rig.engine.snapshot.decision == .stayAwake)
        await rig.run(for: .seconds(10))
        #expect(await rig.engine.snapshot.decision == .allowSleep(.offline))

        rig.readings.set(Readings(battery: nil, thermal: .nominal, lidClosed: false, online: true))
        await rig.run(for: .seconds(5))
        #expect(await rig.engine.snapshot.decision == .stayAwake)
        #expect(await rig.engine.snapshot.offlineFor == .zero)
    }

    @Test("Pause and resume")
    func pause() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")
        await rig.engine.setPaused(true)
        #expect(await rig.engine.snapshot.decision == .allowSleep(.paused))
        #expect(!rig.sleepDisabled)
        await rig.engine.setPaused(false)
        #expect(await rig.engine.snapshot.decision == .stayAwake)
        #expect(rig.sleepDisabled)
    }

    @Test("Changing settings applies at once")
    func settings() async {
        let rig = Rig()
        rig.readings.set(Readings(battery: BatteryStatus(percent: 80, onBattery: true), thermal: .nominal, lidClosed: true, online: true))
        await rig.event("UserPromptSubmit")
        #expect(await rig.engine.snapshot.decision == .allowSleep(.lidClosedOnBattery))
        await rig.engine.setSettings(PolicySettings(allowLidClosedOnBattery: true))
        #expect(await rig.engine.snapshot.decision == .stayAwake)
    }

    @Test("A crashed agent (no Stop) stops counting after 30 minutes of silence")
    func staleSession() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")
        await rig.run(for: .seconds(1795))
        #expect(await rig.engine.snapshot.decision == .stayAwake)
        await rig.run(for: .seconds(10))
        #expect(await rig.engine.snapshot.decision == .allowSleep(.idle))
        #expect(await rig.engine.snapshot.sessions.isEmpty)
    }

    @Test("Helper unreachable is shown, and retried on the next tick")
    func unreachable() async {
        let rig = Rig()
        rig.helper.down.set(true)
        await rig.event("UserPromptSubmit")
        #expect(await rig.engine.snapshot.helper == .unreachable)
        rig.helper.down.set(false)
        _ = await rig.engine.tick()
        #expect(await rig.engine.snapshot.helper == .ok(sleepDisabled: true))
        #expect(rig.sleepDisabled)
    }

    @Test("Helper refusing (its own battery check) is shown")
    func refused() async {
        let rig = Rig()
        rig.helper.world.safety = HelperSafety(battery: BatteryStatus(percent: 4, onBattery: true), thermal: .nominal)
        rig.readings.set(Readings(battery: BatteryStatus(percent: 50, onBattery: false), thermal: .nominal, lidClosed: false, online: true))
        await rig.event("UserPromptSubmit")
        #expect(await rig.engine.snapshot.helper == .refused(.batteryLow))
    }

    @Test("Helper link dropped → lease re-sent on the next tick")
    func disconnected() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")
        let before = rig.helper.sent.get().count
        await rig.engine.helperDisconnected()
        _ = await rig.engine.tick()
        #expect(rig.helper.sent.get().count == before + 1)
        #expect(rig.helper.sent.get().last == .keepAwake(leaseSeconds: 90))
    }

    @Test("Sessions are listed oldest first, with what they're doing")
    func sessionsSorted() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit", session: "a")
        rig.helper.world.advance(.seconds(1))
        await rig.event("PreToolUse", session: "b", extra: #","tool_name":"Bash""#)
        rig.helper.world.advance(.seconds(1))
        await rig.event("Notification", session: "c")
        let sessions = await rig.engine.snapshot.sessions
        #expect(sessions.map(\.id) == ["a", "b", "c"])
        #expect(sessions.map(\.state) == [.working, .working, .waitingForUser])
        #expect(sessions[1].lastToolName == "Bash")
    }

    @Test("Quitting lets the Mac sleep")
    func shutdown() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")
        await rig.engine.shutdown()
        #expect(!rig.sleepDisabled)
        #expect(rig.helper.sent.get().last == .allowSleep)
    }

    @Test("The menu is told about every change")
    func onChange() async {
        let rig = Rig()
        await rig.event("UserPromptSubmit")
        _ = await rig.engine.tick()
        #expect(rig.changes.get() >= 2)
    }
}
