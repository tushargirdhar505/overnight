import Foundation
import CoreGraphics
import IOKit
import Network
import OvernightCore

/// Is the lid closed? Read from the power-management root domain (same as `ioreg`).
/// nil on Macs without a lid.
public enum LidState {
    public static func isClosed() -> Bool? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)
        return value?.takeRetainedValue() as? Bool
    }
}

/// Online/offline from Apple's network path monitor.
public final class NetworkMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "overnight.network")
    private let lock = NSLock()
    private var online = true
    private var reported = false

    public init() {}

    /// Until the first report, assume online: going offline needs evidence.
    public var isOnline: Bool { lock.withLock { online } }
    public var hasReported: Bool { lock.withLock { reported } }

    public func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.withLock {
                self.online = path.status == .satisfied
                self.reported = true
            }
        }
        monitor.start(queue: queue)
    }

    public func stop() { monitor.cancel() }
}

/// Everything the app's guards read, in one go.
public struct SystemReadings: Sendable {
    private let network: NetworkMonitor

    public init(network: NetworkMonitor) { self.network = network }

    public func read() -> Readings {
        let safety = SystemSafety.read()
        return Readings(battery: safety.battery, thermal: safety.thermal,
                        lidClosed: LidState.isClosed() ?? false, online: network.isOnline,
                        idleSeconds: UserActivity.idleSeconds() ?? 0, screenLocked: UserActivity.screenLocked())
    }
}

/// Is someone at the Mac? Used to decide whether approvals go to the phone.
public enum UserActivity {
    /// Seconds since the last keyboard, mouse or trackpad input.
    public static func idleSeconds() -> Double? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOHIDSystem"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        let value = IORegistryEntryCreateCFProperty(service, "HIDIdleTime" as CFString, kCFAllocatorDefault, 0)
        guard let number = value?.takeRetainedValue() as? NSNumber else { return nil }
        return seconds(fromNanoseconds: number.uint64Value)
    }

    static func seconds(fromNanoseconds nanos: UInt64) -> Double {
        Double(nanos) / 1_000_000_000
    }

    /// The login window's lock screen is showing.
    public static func screenLocked() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (session["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }
}
