import Foundation
import Testing
@testable import OvernightCore

@Suite("Password helper install (free downloads)")
struct ClassicHelperInstallTests {
    private let label = "tech.tushargirdhar.overnight.helper"

    @Test("Files go to the standard protected places")
    func paths() {
        #expect(ClassicHelperInstall.helperPath(label: label) == "/Library/PrivilegedHelperTools/\(label)")
        #expect(ClassicHelperInstall.plistPath(label: label) == "/Library/LaunchDaemons/\(label).plist")
    }

    @Test("The launchd job runs the copied helper, at boot, kept alive, with our XPC name")
    func plist() throws {
        let data = ClassicHelperInstall.plist(label: label, program: "/Library/PrivilegedHelperTools/\(label)",
                                              appIdentifier: "tech.tushargirdhar.overnight")
        let p = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(p["Label"] as? String == label)
        #expect(p["Program"] as? String == "/Library/PrivilegedHelperTools/\(label)")
        #expect(p["RunAtLoad"] as? Bool == true)
        #expect(p["KeepAlive"] as? Bool == true)
        #expect((p["MachServices"] as? [String: Bool])?[label] == true)
        #expect(p["AssociatedBundleIdentifiers"] as? [String] == ["tech.tushargirdhar.overnight"])
        #expect(p["BundleProgram"] == nil)
    }

    @Test("Shell quoting survives spaces, quotes and $")
    func quoting() {
        #expect(ClassicHelperInstall.quote("/Apps/My App.app") == "'/Apps/My App.app'")
        #expect(ClassicHelperInstall.quote("it's $HOME") == #"'it'\''s $HOME'"#)
    }

    @Test("Install script: copies as root-owned, clears download marks, (re)loads the job")
    func installScript() {
        let s = ClassicHelperInstall.installScript(label: label, bundledHelper: "/Apps/My App.app/Contents/MacOS/overnight-helper",
                                                   plistSource: "/tmp/x/job.plist")
        #expect(s.hasPrefix("set -e\n"))
        #expect(s.contains("/usr/bin/install -m 0755 -o root -g wheel '/Apps/My App.app/Contents/MacOS/overnight-helper' '/Library/PrivilegedHelperTools/\(label)'"))
        #expect(s.contains("/usr/bin/install -m 0644 -o root -g wheel '/tmp/x/job.plist' '/Library/LaunchDaemons/\(label).plist'"))
        #expect(s.contains("/usr/bin/xattr -c '/Library/PrivilegedHelperTools/\(label)'"))
        let bootout = s.range(of: "/bin/launchctl bootout system/\(label)")
        let bootstrap = s.range(of: "/bin/launchctl bootstrap system '/Library/LaunchDaemons/\(label).plist'")
        #expect(bootout != nil && bootstrap != nil)
        if let bootout, let bootstrap { #expect(bootout.lowerBound < bootstrap.lowerBound) }
    }

    @Test("Uninstall script: stops the job (the helper restores sleep), then removes both files")
    func uninstallScript() {
        let s = ClassicHelperInstall.uninstallScript(label: label)
        #expect(s.contains("/bin/launchctl bootout system/\(label)"))
        #expect(s.contains("/bin/rm -f '/Library/LaunchDaemons/\(label).plist' '/Library/PrivilegedHelperTools/\(label)'"))
    }

    @Test("AppleScript wrapper escapes quotes and backslashes, and asks for admin rights")
    func appleScript() {
        let a = ClassicHelperInstall.appleScript(shell: #"echo "hi" \ 'x'"#)
        #expect(a == #"do shell script "echo \"hi\" \\ 'x'" with administrator privileges"#)
    }

    @Test("Status: installed and matching → enabled; outdated or missing → install needed")
    func status() {
        let helper = Data("v2".utf8)
        #expect(ClassicHelperInstall.status(plistInstalled: true, installedHelper: helper, bundledHelper: helper) == .enabled)
        #expect(ClassicHelperInstall.status(plistInstalled: true, installedHelper: Data("v1".utf8), bundledHelper: helper) == .outdated)
        #expect(ClassicHelperInstall.status(plistInstalled: false, installedHelper: helper, bundledHelper: helper) == .notInstalled)
        #expect(ClassicHelperInstall.status(plistInstalled: true, installedHelper: nil, bundledHelper: helper) == .notInstalled)
        #expect(ClassicHelperInstall.status(plistInstalled: true, installedHelper: helper, bundledHelper: nil) == .enabled)
    }
}

@Suite("App location")
struct AppLocationTests {
    @Test("Running from a temporary copy (opened in Downloads) is flagged")
    func translocated() {
        let p = "/private/var/folders/27/x/T/AppTranslocation/4586/d/Overnight.app"
        #expect(AppLocation.problem(bundlePath: p) != nil)
        #expect(AppLocation.problem(bundlePath: p)?.contains("Applications") == true)
    }

    @Test("Applications folders and developer builds are fine")
    func fine() {
        #expect(AppLocation.problem(bundlePath: "/Applications/Overnight.app") == nil)
        #expect(AppLocation.problem(bundlePath: "/Users/me/Applications/Overnight.app") == nil)
        #expect(AppLocation.problem(bundlePath: "/Users/me/overnight/build/Overnight.app") == nil)
    }
}
