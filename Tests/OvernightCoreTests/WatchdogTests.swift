import Testing
@testable import OvernightCore

@Suite("Watchdog (root helper's lease)")
struct WatchdogTests {

    private let t0 = ContinuousClock.now
    private let safe = HelperSafety(battery: BatteryStatus(percent: 80, onBattery: false), thermal: .nominal)

    @Test("Starts letting the Mac sleep")
    func startsAsleepAllowed() {
        let dog = Watchdog()
        #expect(!dog.wantsSleepDisabled)
        #expect(dog.leaseExpiry == nil)
    }

    @Test("A keep-awake lease holds the Mac awake until it runs out")
    func leaseHolds() {
        var dog = Watchdog()
        #expect(dog.keepAwake(for: .seconds(90), now: t0, safety: safe) == .accepted)
        #expect(dog.wantsSleepDisabled)

        dog.tick(now: t0 + .seconds(89), safety: safe)
        #expect(dog.wantsSleepDisabled)

        dog.tick(now: t0 + .seconds(90), safety: safe)
        #expect(!dog.wantsSleepDisabled, "lease ran out: the app stopped renewing")
    }

    @Test("Renewing pushes the expiry forward")
    func renew() {
        var dog = Watchdog()
        _ = dog.keepAwake(for: .seconds(90), now: t0, safety: safe)
        _ = dog.keepAwake(for: .seconds(90), now: t0 + .seconds(60), safety: safe)
        dog.tick(now: t0 + .seconds(120), safety: safe)
        #expect(dog.wantsSleepDisabled)
        #expect(dog.leaseExpiry == t0 + .seconds(150))
    }

    @Test("A renewal replaces the expiry, even when shorter")
    func shorterRenewal() {
        var dog = Watchdog()
        _ = dog.keepAwake(for: .seconds(300), now: t0, safety: safe)
        _ = dog.keepAwake(for: .seconds(10), now: t0 + .seconds(1), safety: safe)
        #expect(dog.leaseExpiry == t0 + .seconds(11))
    }

    @Test("Leases are clamped to 10 s … 5 min, so a bad app can't hold the Mac forever")
    func clamped() {
        var dog = Watchdog()
        _ = dog.keepAwake(for: .seconds(86_400), now: t0, safety: safe)
        #expect(dog.leaseExpiry == t0 + Watchdog.maxLease)
        _ = dog.keepAwake(for: .zero, now: t0, safety: safe)
        #expect(dog.leaseExpiry == t0 + Watchdog.minLease)
        #expect(Watchdog.maxLease == .seconds(300))
        #expect(Watchdog.minLease == .seconds(10))
    }

    @Test("allowSleep ends the lease at once")
    func allowSleep() {
        var dog = Watchdog()
        _ = dog.keepAwake(for: .seconds(90), now: t0, safety: safe)
        dog.allowSleep()
        #expect(!dog.wantsSleepDisabled)
        #expect(dog.leaseExpiry == nil)
    }

    @Test("Refuses to keep awake when the battery is at or below 5% on battery",
          arguments: [(5, true, false), (4, true, false), (6, true, true), (1, false, true)])
    func batteryBackstop(percent: Int, onBattery: Bool, accepted: Bool) {
        var dog = Watchdog()
        let safety = HelperSafety(battery: BatteryStatus(percent: percent, onBattery: onBattery), thermal: .nominal)
        let result = dog.keepAwake(for: .seconds(90), now: t0, safety: safety)
        #expect((result == .accepted) == accepted)
        #expect(dog.wantsSleepDisabled == accepted)
        if !accepted { #expect(result == .refused(.batteryLow)) }
    }

    @Test("Refuses at critical heat (the app's own policy already backs off at 'serious')")
    func heatBackstop() {
        var dog = Watchdog()
        #expect(dog.keepAwake(for: .seconds(90), now: t0,
                              safety: HelperSafety(battery: nil, thermal: .critical)) == .refused(.tooHot))
        #expect(dog.keepAwake(for: .seconds(90), now: t0,
                              safety: HelperSafety(battery: nil, thermal: .serious)) == .accepted)
    }

    @Test("A refused renewal ends the current lease at once")
    func refusedRenewal() {
        var dog = Watchdog()
        _ = dog.keepAwake(for: .seconds(300), now: t0, safety: safe)
        _ = dog.keepAwake(for: .seconds(300), now: t0 + .seconds(1),
                          safety: HelperSafety(battery: nil, thermal: .critical))
        #expect(!dog.wantsSleepDisabled)
    }

    @Test("A desktop Mac (no battery) is fine")
    func desktop() {
        var dog = Watchdog()
        #expect(dog.keepAwake(for: .seconds(90), now: t0, safety: HelperSafety(battery: nil, thermal: .nominal)) == .accepted)
    }

    @Test("Danger during a lease ends it on the next tick")
    func dangerMidLease() {
        var dog = Watchdog()
        _ = dog.keepAwake(for: .seconds(300), now: t0, safety: safe)
        dog.tick(now: t0 + .seconds(5),
                 safety: HelperSafety(battery: BatteryStatus(percent: 5, onBattery: true), thermal: .nominal))
        #expect(!dog.wantsSleepDisabled)
        #expect(dog.leaseExpiry == nil, "the app must ask again once it's safe")
    }

    @Test("Time remaining on the lease")
    func remaining() {
        var dog = Watchdog()
        #expect(dog.remaining(now: t0) == nil)
        _ = dog.keepAwake(for: .seconds(90), now: t0, safety: safe)
        #expect(dog.remaining(now: t0 + .seconds(30)) == .seconds(60))
    }
}
