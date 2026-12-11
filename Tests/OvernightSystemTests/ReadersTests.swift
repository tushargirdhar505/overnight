import Foundation
import Testing
import OvernightCore
@testable import OvernightSystem

@Suite("Integration: lid and network readers (real system)")
struct ReadersTests {

    @Test("Lid state matches ioreg")
    func lid() throws {
        let ioreg = try ProcessRunner().run("/usr/sbin/ioreg", ["-r", "-k", "AppleClamshellState", "-d", "1"],
                                            timeout: .seconds(5)).stdout
        let expected: Bool? = ioreg.contains(#""AppleClamshellState" = Yes"#) ? true
            : ioreg.contains(#""AppleClamshellState" = No"#) ? false : nil
        #expect(LidState.isClosed() == expected)
    }

    @Test("Network monitor reports a status soon after starting")
    func network() async throws {
        let monitor = NetworkMonitor()
        monitor.start(); defer { monitor.stop() }
        for _ in 0..<40 where !monitor.hasReported { try await Task.sleep(for: .milliseconds(50)) }
        #expect(monitor.hasReported)
        // Online unless this Mac really is offline right now.
        let online = (try? ProcessRunner().run("/usr/bin/curl", ["-s", "-m", "3", "-o", "/dev/null", "https://www.apple.com"],
                                               timeout: .seconds(5)).status == 0) ?? false
        if online { #expect(monitor.isOnline) }
    }

    @Test("Before its first report the monitor assumes online (the offline guard needs evidence)")
    func assumesOnline() {
        #expect(NetworkMonitor().isOnline)
    }

    @Test("All readings together")
    func combined() {
        let r = SystemReadings(network: NetworkMonitor()).read()
        #expect(r.lidClosed == (LidState.isClosed() ?? false))
        #expect(r.thermal == SystemSafety.read().thermal)
    }
}
