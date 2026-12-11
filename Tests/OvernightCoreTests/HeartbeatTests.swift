import Foundation
import Testing
@testable import OvernightCore

@Suite("Heartbeat planner (app side)")
struct HeartbeatPlannerTests {

    private let t0 = ContinuousClock.now

    @Test("Timing leaves room for two missed heartbeats, within the helper's limits")
    func timing() {
        #expect(HeartbeatPlanner.lease >= HeartbeatPlanner.renewEvery * 3)
        #expect(HeartbeatPlanner.lease <= Watchdog.maxLease)
        #expect(HeartbeatPlanner.lease >= Watchdog.minLease)
    }

    @Test("Stay awake → keepAwake now, then every 30 s")
    func renews() {
        var p = HeartbeatPlanner()
        #expect(p.next(.stayAwake, now: t0) == .keepAwake(leaseSeconds: 90))
        #expect(p.next(.stayAwake, now: t0 + .seconds(29)) == nil)
        #expect(p.next(.stayAwake, now: t0 + .seconds(30)) == .keepAwake(leaseSeconds: 90))
        #expect(p.next(.stayAwake, now: t0 + .seconds(31)) == nil)
    }

    @Test("On launch, allowSleep is sent once (a previous run may have left a lease)")
    func launchAllowsSleep() {
        var p = HeartbeatPlanner()
        #expect(p.next(.allowSleep(.idle), now: t0) == .allowSleep)
        #expect(p.next(.allowSleep(.idle), now: t0 + .seconds(60)) == nil)
    }

    @Test("Switching to allow sleep sends allowSleep at once, not after the lease")
    func switchToSleep() {
        var p = HeartbeatPlanner()
        _ = p.next(.stayAwake, now: t0)
        #expect(p.next(.allowSleep(.batteryLow), now: t0 + .seconds(1)) == .allowSleep)
    }

    @Test("Switching back to stay awake sends keepAwake at once")
    func switchBack() {
        var p = HeartbeatPlanner()
        _ = p.next(.stayAwake, now: t0)
        _ = p.next(.allowSleep(.idle), now: t0 + .seconds(1))
        #expect(p.next(.stayAwake, now: t0 + .seconds(2)) == .keepAwake(leaseSeconds: 90))
    }

    @Test("A failed send is retried on the next call", arguments: [true, false])
    func retryAfterFailure(stayAwake: Bool) {
        var p = HeartbeatPlanner()
        let decision: PolicyDecision = stayAwake ? .stayAwake : .allowSleep(.idle)
        let first = p.next(decision, now: t0)
        p.sendFailed()
        #expect(p.next(decision, now: t0 + .seconds(1)) == first)
    }

    @Test("Reply doesn't match what we asked → resend on the next call, not in 30 s")
    func mismatchedReply() {
        var p = HeartbeatPlanner()
        _ = p.next(.stayAwake, now: t0)
        p.received(HelperReply(sleepDisabled: false, error: "could not change the sleep setting"))
        #expect(p.next(.stayAwake, now: t0 + .seconds(5)) == .keepAwake(leaseSeconds: 90))

        _ = p.next(.allowSleep(.idle), now: t0 + .seconds(6))
        p.received(HelperReply(sleepDisabled: true))
        #expect(p.next(.allowSleep(.idle), now: t0 + .seconds(7)) == .allowSleep)
    }

    @Test("Matching reply → nothing more to send")
    func matchingReply() {
        var p = HeartbeatPlanner()
        _ = p.next(.stayAwake, now: t0)
        p.received(HelperReply(sleepDisabled: true, leaseRemainingSeconds: 90))
        #expect(p.next(.stayAwake, now: t0 + .seconds(5)) == nil)
    }

    @Test("A refused lease is asked again only at the normal renewal time")
    func refusedReply() {
        var p = HeartbeatPlanner()
        _ = p.next(.stayAwake, now: t0)
        p.received(HelperReply(sleepDisabled: false, refused: .tooHot))
        #expect(p.next(.stayAwake, now: t0 + .seconds(5)) == nil)
        #expect(p.next(.stayAwake, now: t0 + .seconds(30)) != nil)
    }
}

@Suite("pmset")
struct PmsetTests {

    private let sample = """
        System-wide power settings:
         SleepDisabled\t\t1
        Currently in use:
         standby              1
         sleep                1
        """

    @Test("Reads SleepDisabled from `pmset -g`")
    func parse() {
        #expect(Pmset.sleepDisabled(fromSettingsOutput: sample) == true)
        #expect(Pmset.sleepDisabled(fromSettingsOutput: sample.replacingOccurrences(of: "\t1", with: "\t0")) == false)
    }

    @Test("Missing or odd value → unknown", arguments: ["", "Currently in use:\n sleep 1", " SleepDisabled\t\tyes"])
    func unknown(output: String) {
        #expect(Pmset.sleepDisabled(fromSettingsOutput: output) == nil)
    }

    @Test("Command for each state")
    func arguments() {
        #expect(Pmset.path == "/usr/bin/pmset")
        #expect(Pmset.arguments(sleepDisabled: true) == ["-a", "disablesleep", "1"])
        #expect(Pmset.arguments(sleepDisabled: false) == ["-a", "disablesleep", "0"])
    }

    @Test("Parses this Mac's real `pmset -g` output", .enabled(if: FileManager.default.isExecutableFile(atPath: "/usr/bin/pmset")))
    func realOutput() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Pmset.path)
        process.arguments = ["-g"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(Pmset.sleepDisabled(fromSettingsOutput: output) != nil)
    }
}
