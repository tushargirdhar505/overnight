import Foundation
import Testing
@testable import OvernightSystem

@Suite("Helper startup checks")
struct HelperStartupTests {

    private let signed = CodeSigningIdentity(identifier: "tech.tushargirdhar.overnight.helper", teamID: "AB12CD34EF")

    @Test("Root + team-signed → only our app, from the same team, may connect")
    func ok() throws {
        let requirement = try HelperStartup.clientRequirement(uid: 0, identity: signed).get()
        #expect(requirement == #"identifier "tech.tushargirdhar.overnight" and anchor apple generic and certificate leaf[subject.OU] = "AB12CD34EF""#)
    }

    @Test("Refuses to run as a normal user")
    func notRoot() {
        #expect(HelperStartup.clientRequirement(uid: 501, identity: signed) == .failure(.notRoot))
    }

    @Test("Refuses to run unsigned, or ad-hoc signed under another name")
    func unsigned() {
        #expect(HelperStartup.clientRequirement(uid: 0, identity: nil) == .failure(.notSigned))
        #expect(HelperStartup.clientRequirement(uid: 0, identity: CodeSigningIdentity(identifier: "x", teamID: nil))
                == .failure(.notSigned))
    }

    @Test("Ad-hoc signed download (no team): our app is recognised by its app ID only")
    func adHoc() throws {
        let adHoc = CodeSigningIdentity(identifier: "tech.tushargirdhar.overnight.helper", teamID: nil)
        let requirement = try HelperStartup.clientRequirement(uid: 0, identity: adHoc).get()
        #expect(requirement == #"identifier "tech.tushargirdhar.overnight""#)
        #expect(HelperStartup.clientRequirement(uid: 501, identity: adHoc) == .failure(.notRoot))
    }

    @Test("Error messages say what to do")
    func messages() {
        #expect(HelperStartup.Failure.notRoot.message.contains("root"))
        #expect(HelperStartup.Failure.notSigned.message.contains("sign"))
    }

    @Test("Tick interval is well inside the shortest lease")
    func tick() {
        #expect(HelperStartup.tickInterval <= .seconds(5))
    }
}
