import Foundation
import Testing
@testable import OvernightCore

/// Runs the real `overnight-helper` the wrong way (as a normal user, unsigned):
/// it must refuse, explain, and change nothing.
@Suite("Integration: overnight-helper binary")
struct HelperBinaryTests {

    static let helper = BridgeBinaryTests.binary.deletingLastPathComponent().appendingPathComponent("overnight-helper")

    private func sleepDisabled() async throws -> Bool? {
        let r = try await HookInstallTests.run("/usr/bin/pmset", ["-g"])
        return Pmset.sleepDisabled(fromSettingsOutput: r.out)
    }

    @Test("The helper was built")
    func exists() {
        #expect(FileManager.default.isExecutableFile(atPath: Self.helper.path))
    }

    @Test("As a normal user: exits 1 at once, says it needs root, touches nothing", .enabled(if: getuid() != 0))
    func refusesWithoutRoot() async throws {
        let before = try await sleepDisabled()
        let start = ContinuousClock.now
        let r = try await HookInstallTests.run(Self.helper.path, [])
        #expect(r.code == 1)
        #expect(r.err.contains("must run as root"))
        #expect(ContinuousClock.now - start < .seconds(3))
        #expect(try await sleepDisabled() == before)
    }
}
