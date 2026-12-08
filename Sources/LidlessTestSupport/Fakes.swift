// Test doubles shared by the unit and integration test targets. Not shipped.

import Foundation
import LidlessCore

/// Records every pmset-style call; can be told to fail.
public final class FakeSleepControl: SleepControl, @unchecked Sendable {
    public init() {}
    private let lock = NSLock()
    private var _calls: [Bool] = []
    private var _failNext = 0
    public var calls: [Bool] { lock.withLock { _calls } }
    public func failNext(_ n: Int) { lock.withLock { _failNext = n } }
    public func setSleepDisabled(_ disabled: Bool) throws {
        try lock.withLock {
            _calls.append(disabled)
            if _failNext > 0 { _failNext -= 1; throw POSIXError(.EIO) }
        }
    }
}

/// Manually advanced time and safety readings.
public final class FakeWorld: @unchecked Sendable {
    public init() {}
    private let lock = NSLock()
    private var _now = ContinuousClock.now
    private var _safety = HelperSafety(battery: BatteryStatus(percent: 80, onBattery: false), thermal: .nominal)
    public var now: ContinuousClock.Instant { lock.withLock { _now } }
    public var safety: HelperSafety { get { lock.withLock { _safety } } set { lock.withLock { _safety = newValue } } }
    public func advance(_ d: Duration) { lock.withLock { _now += d } }
}

/// Tiny thread-safe box for test bookkeeping.
public final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSLock()
    public init(_ value: Value) { self.value = value }
    public func get() -> Value { lock.withLock { value } }
    public func set(_ new: Value) { lock.withLock { value = new } }
    public func update(_ body: (inout Value) -> Void) { lock.withLock { body(&value) } }
}
