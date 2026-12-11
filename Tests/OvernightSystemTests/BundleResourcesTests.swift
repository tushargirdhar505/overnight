import Foundation
import Testing
import OvernightCore
@testable import OvernightSystem

/// The checked-in plists that the build script copies into Overnight.app.
/// A typo here means launchd silently never starts the helper, so pin every key.
@Suite("App bundle plists")
struct BundleResourcesTests {

    static let resources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources")

    private func plist(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: Self.resources.appendingPathComponent(name))
        return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("Info.plist identifies the app and its executable")
    func infoPlist() throws {
        let info = try plist("Info.plist")
        #expect(info["CFBundleIdentifier"] as? String == HelperIdentity.appIdentifier)
        #expect(info["CFBundleExecutable"] as? String == "Overnight")
        #expect(info["CFBundlePackageType"] as? String == "APPL")
        #expect(info["CFBundleShortVersionString"] as? String == Overnight.version)
        #expect(info["LSMinimumSystemVersion"] as? String == "15.0")
        #expect(info["LSUIElement"] as? Bool == true, "menu bar app: no Dock icon")
    }

    @Test("Launchd plist runs the bundled helper and publishes its XPC service")
    func launchdPlist() throws {
        let daemon = try plist(HelperIdentity.launchdPlistName)
        #expect(daemon["Label"] as? String == HelperIdentity.helperIdentifier)
        #expect(daemon["BundleProgram"] as? String == "Contents/MacOS/overnight-helper")
        #expect(daemon["MachServices"] as? [String: Bool] == [HelperIdentity.machServiceName: true])
        #expect(daemon["AssociatedBundleIdentifiers"] as? [String] == [HelperIdentity.appIdentifier])
        // SleepDisabled survives a reboot. Start at boot so the helper's startup restore runs
        // even if the Mac crashed while sleep was off; relaunch it if it ever dies.
        #expect(daemon["RunAtLoad"] as? Bool == true)
        #expect(daemon["KeepAlive"] as? Bool == true)
        #expect(daemon["Program"] == nil, "Program would bypass the bundle-relative path")
    }

    @Test("Plist name is the label + .plist")
    func plistName() {
        #expect(HelperIdentity.launchdPlistName == "tech.tushargirdhar.overnight.helper.plist")
    }
}
