// Test doubles shared by the unit and integration test targets. Not shipped.

import Foundation
import OvernightCore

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

/// A secret store in memory (the real one is the Keychain).
public final class MemorySecretStore: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    public var failWrites = false
    public init(_ value: String? = nil) { self.value = value }
    public var stored: String? { lock.withLock { value } }
    public func read() throws -> String? { lock.withLock { value } }
    public func write(_ secret: String) throws {
        if failWrites { throw POSIXError(.EACCES) }
        lock.withLock { value = secret }
    }
    public func delete() throws { lock.withLock { value = nil } }
}

/// Runs `operation`, giving up after `limit`. Returns nil if it took too long, so a test
/// that would hang (an approval nobody answers) fails quickly instead.
public func within<T: Sendable>(_ limit: Duration = .seconds(5),
                                _ operation: @escaping @Sendable () async -> T) async -> T? {
    let box = Locked<CheckedContinuation<T?, Never>?>(nil)
    @Sendable func finish(_ value: T?) {
        var c: CheckedContinuation<T?, Never>?
        box.update { c = $0; $0 = nil }
        c?.resume(returning: value)
    }
    return await withCheckedContinuation { continuation in
        box.set(continuation)
        Task { finish(await operation()) }
        Task { try? await Task.sleep(for: limit); finish(nil) }
    }
}

extension Task where Failure == Never {
    /// The task's result, or nil if it isn't done within `limit`.
    public func value(within limit: Duration = .seconds(5)) async -> Success? {
        await OvernightTestSupport.within(limit) { await self.value }
    }
}
