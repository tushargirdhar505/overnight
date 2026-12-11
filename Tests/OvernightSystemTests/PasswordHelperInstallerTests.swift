import Foundation
import Testing
import OvernightCore
@testable import OvernightSystem

@Suite("Password helper installer")
struct PasswordHelperInstallerTests {
    final class Fake: @unchecked Sendable {
        var files: [String: Data] = [:]
        var ran: [String] = []
        var fail = false
    }

    private let bundled = "/Apps/Overnight.app/Contents/MacOS/overnight-helper"
    private let label = HelperIdentity.helperIdentifier

    private func installer(_ fake: Fake) -> PasswordHelperInstaller {
        PasswordHelperInstaller(
            bundledHelper: bundled,
            read: { fake.files[$0] },
            writeTemp: { data in fake.files["/tmp/job.plist"] = data; return "/tmp/job.plist" },
            runAsAdmin: { script in
                fake.ran.append(script)
                if fake.fail { throw PasswordHelperInstaller.Failure.cancelled }
            })
    }

    @Test("Status follows what's installed")
    func status() {
        let fake = Fake()
        #expect(installer(fake).status == .notRegistered)
        fake.files[bundled] = Data("v2".utf8)
        fake.files[ClassicHelperInstall.plistPath(label: label)] = Data()
        fake.files[ClassicHelperInstall.helperPath(label: label)] = Data("v1".utf8)
        #expect(installer(fake).status == .notRegistered, "outdated → install again")
        fake.files[ClassicHelperInstall.helperPath(label: label)] = Data("v2".utf8)
        #expect(installer(fake).status == .enabled)
    }

    @Test("Install writes the job file and runs the install script as admin")
    func install() throws {
        let fake = Fake()
        try installer(fake).register()
        let plist = try #require(fake.files["/tmp/job.plist"])
        let job = try #require(try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any])
        #expect(job["Program"] as? String == ClassicHelperInstall.helperPath(label: label))
        #expect(fake.ran == [ClassicHelperInstall.appleScript(shell: ClassicHelperInstall.installScript(
            label: label, bundledHelper: bundled, plistSource: "/tmp/job.plist"))])
    }

    @Test("Uninstall runs the uninstall script as admin")
    func uninstall() throws {
        let fake = Fake()
        try installer(fake).unregister()
        #expect(fake.ran == [ClassicHelperInstall.appleScript(shell: ClassicHelperInstall.uninstallScript(label: label))])
    }

    @Test("Cancelling the password prompt is reported")
    func cancelled() {
        let fake = Fake(); fake.fail = true
        #expect(throws: PasswordHelperInstaller.Failure.cancelled) { try installer(fake).register() }
    }

    @Test("Team-signed apps use macOS's registration; free downloads use the password install")
    func choice() {
        #expect(HelperInstallers.make(teamID: "AB12CD34EF", bundlePath: "/Apps/Overnight.app") is SMAppServiceInstaller)
        #expect(HelperInstallers.make(teamID: nil, bundlePath: "/Apps/Overnight.app") is PasswordHelperInstaller)
    }

    @Test("AppleScript errors map to plain failures")
    func errors() {
        #expect(PasswordHelperInstaller.Failure(appleScriptError: -128) == .cancelled)
        #expect(PasswordHelperInstaller.Failure(appleScriptError: 1) == .failed(1))
        #expect(!PasswordHelperInstaller.Failure.cancelled.message.isEmpty)
    }
}
