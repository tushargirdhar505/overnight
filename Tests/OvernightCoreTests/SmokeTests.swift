import Testing
@testable import OvernightCore

@Suite("Smoke")
struct SmokeTests {
    @Test("Package builds and exposes a version")
    func version() {
        #expect(Overnight.version == "0.1.0")
    }
}
