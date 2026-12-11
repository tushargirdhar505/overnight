import ServiceManagement
import Testing
@testable import OvernightSystem

@Suite("SMAppService adapter")
struct SMAppServiceTests {

    @Test("macOS statuses map one-to-one")
    func mapping() {
        #expect(HelperInstallStatus(.enabled) == .enabled)
        #expect(HelperInstallStatus(.notRegistered) == .notRegistered)
        #expect(HelperInstallStatus(.requiresApproval) == .requiresApproval)
        #expect(HelperInstallStatus(.notFound) == .notFound)
    }

    @Test("Outside Overnight.app there is no helper plist: notFound (read-only check)")
    func outsideBundle() {
        #expect(SMAppServiceInstaller().status == .notFound)
    }
}
