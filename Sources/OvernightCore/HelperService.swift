import Foundation

/// The one thing the helper does to the system. Real version (part 2): `pmset -a disablesleep 0|1`.
public protocol SleepControl: Sendable {
    func setSleepDisabled(_ disabled: Bool) throws
}

/// The root helper's brain: watchdog + reconcile loop. Transport-free and clock-injected.
///
/// Reconcile: after every message and every tick, compare what the watchdog wants with
/// what was last applied *successfully*. If they differ (or the last call failed), apply
/// again. So a failed `pmset` is retried, and pmset isn't called when nothing changed.
public final class HelperService: @unchecked Sendable {
    private let control: SleepControl
    private let now: @Sendable () -> ContinuousClock.Instant
    private let safety: @Sendable () -> HelperSafety
    private let lock = NSLock()

    private var watchdog = Watchdog()
    /// nil = unknown (never applied, or the last attempt failed).
    private var applied: Bool?

    public init(control: SleepControl,
                now: @escaping @Sendable () -> ContinuousClock.Instant,
                safety: @escaping @Sendable () -> HelperSafety) {
        self.control = control
        self.now = now
        self.safety = safety
    }

    /// Always restores sleep first: a previous helper may have crashed holding it off.
    public func start() {
        lock.withLock {
            watchdog.allowSleep()
            applied = nil
            _ = reconcile()
        }
    }

    public func tick() {
        lock.withLock {
            watchdog.tick(now: now(), safety: safety())
            _ = reconcile()
        }
    }

    /// Restore sleep before the helper exits.
    public func shutdown() {
        lock.withLock {
            watchdog.allowSleep()
            _ = reconcile()
        }
    }

    /// One request in, one reply out. Never throws: bad input gets an error reply.
    public func handle(_ data: Data) -> Data {
        let reply: HelperReply = lock.withLock {
            let time = now()
            watchdog.tick(now: time, safety: safety())

            let request: HelperRequest
            do { request = try HelperMessages.decodeRequest(data) } catch {
                return makeReply(now: time, error: "bad request")
            }

            var refused: RefusalReason?
            switch request {
            case .keepAwake(let seconds):
                if case .refused(let reason) = watchdog.keepAwake(for: .seconds(seconds), now: time, safety: safety()) {
                    refused = reason
                }
            case .allowSleep:
                watchdog.allowSleep()
            case .status:
                break
            }
            let ok = reconcile()
            return makeReply(now: time, refused: refused, error: ok ? nil : "could not change the sleep setting")
        }
        return (try? HelperMessages.encode(reply)) ?? Data()
    }

    // MARK: - Under the lock

    /// Returns false if the system call failed (it will be retried next tick).
    private func reconcile() -> Bool {
        let wanted = watchdog.wantsSleepDisabled
        guard applied != wanted else { return true }
        do {
            try control.setSleepDisabled(wanted)
            applied = wanted
            return true
        } catch {
            applied = nil
            return false
        }
    }

    private func makeReply(now: ContinuousClock.Instant, refused: RefusalReason? = nil, error: String? = nil) -> HelperReply {
        let remaining = watchdog.remaining(now: now).map { Int($0.components.seconds) }
        return HelperReply(sleepDisabled: applied == true, leaseRemainingSeconds: remaining,
                           refused: refused, error: error)
    }
}
