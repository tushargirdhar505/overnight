import Testing
@testable import LidlessCore

@Suite("Smoke")
struct SmokeTests {
    @Test("Package builds and exposes a version")
    func version() {
        #expect(Lidless.version == "0.1.0")
    }
}
