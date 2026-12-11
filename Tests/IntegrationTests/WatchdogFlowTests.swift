import Foundation
import Testing
@testable import OvernightCore
import OvernightTestSupport

/// App side (policy → heartbeat planner) and helper side (service → watchdog → sleep control),
/// talking through the real JSON messages, driven by a fake clock through simulated hours.
@Suite("Integration: app ↔ helper watchdog")
struct WatchdogFlowTests {

    final class Rig: @unchecked Sendable {
        let control = FakeSleepControl()
        let world = FakeWorld()
        var helper: HelperService
        var planner = HeartbeatPlanner()
        var appAlive = true
        var activeSessions = 1
        /// Seconds of fake time during which sleep was disabled.
        var awakeSeconds = 0

        init() {
            let world = self.world
            helper = HelperService(control: control, now: { world.now }, safety: { world.safety })
            helper.start()
        }

        /// One 5-second step: the app runs its loop (if alive), the helper ticks.
        func step() throws {
            if appAlive {
                let decision = Policy.decide(PolicyInput(
                    battery: world.safety.battery, thermal: world.safety.thermal,
                    activeSessions: activeSessions, offlineFor: .zero, lidClosed: true,
                    settings: PolicySettings(allowLidClosedOnBattery: true)))
                if let request = planner.next(decision, now: world.now) {
                    let reply = try HelperMessages.decodeReply(helper.handle(HelperMessages.encode(request)))
                    planner.received(reply)
                }
            }
            helper.tick()
            if control.calls.last == true { awakeSeconds += 5 }
            world.advance(.seconds(5))
        }

        func run(for duration: Duration) throws {
            for _ in 0..<Int(duration.components.seconds / 5) { try step() }
        }

        var sleepDisabled: Bool { control.calls.last == true }
    }

    @Test("A long agent run: awake the whole time, no flapping, pmset called once")
    func longRun() throws {
        let rig = Rig()
        try rig.run(for: .seconds(4 * 3600))
        #expect(rig.sleepDisabled)
        #expect(rig.control.calls == [false, true])
    }

    @Test("Agent finishes → sleep restored within one step")
    func agentFinishes() throws {
        let rig = Rig()
        try rig.run(for: .seconds(600))
        rig.activeSessions = 0
        try rig.step()
        #expect(!rig.sleepDisabled)
    }

    @Test("App crashes → helper restores sleep within the 90 s lease, on its own")
    func appCrashes() throws {
        let rig = Rig()
        try rig.run(for: .seconds(600))
        rig.appAlive = false
        let awakeBefore = rig.awakeSeconds
        try rig.run(for: .seconds(600))
        #expect(!rig.sleepDisabled)
        #expect(rig.awakeSeconds - awakeBefore <= 90)
    }

    @Test("App keeps asking while the battery dies → helper backstop wins")
    func batteryDies() throws {
        let rig = Rig()
        try rig.run(for: .seconds(60))
        // Simulate a buggy app policy: battery floor ignored by the app, not by the helper.
        rig.world.safety = HelperSafety(battery: BatteryStatus(percent: 4, onBattery: true), thermal: .nominal)
        rig.helper.tick()
        #expect(!rig.sleepDisabled)
        _ = rig.helper.handle(try HelperMessages.encode(HelperRequest.keepAwake(leaseSeconds: 300)))
        #expect(!rig.sleepDisabled)
    }

    @Test("pmset fails once → retried, and the app ends up awake again within a step or two")
    func transientFailure() throws {
        let rig = Rig()
        try rig.run(for: .seconds(60))
        rig.activeSessions = 0
        rig.control.failNext(1)
        try rig.step()                    // allowSleep: pmset fails, helper retries on its tick
        #expect(!rig.sleepDisabled)
        rig.activeSessions = 1
        rig.control.failNext(1)
        try rig.run(for: .seconds(10))    // keepAwake fails, reply says so, app resends next step
        #expect(rig.sleepDisabled)
    }

    @Test("Helper restarts (crash/upgrade) → sleep is safe at once, app re-asks when told the link dropped")
    func helperRestarts() throws {
        let rig = Rig()
        try rig.run(for: .seconds(60))
        let world = rig.world
        rig.helper = HelperService(control: rig.control, now: { world.now }, safety: { world.safety })
        rig.helper.start()
        #expect(!rig.sleepDisabled)
        rig.planner.sendFailed()          // part 2: XPC invalidation handler does this
        try rig.step()
        #expect(rig.sleepDisabled)
    }
}
