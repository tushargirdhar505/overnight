import Foundation
import Testing

@Suite("App icon")
struct AppIconTests {
    private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()

    @Test("Info.plist names the icon")
    func plistNamesIcon() throws {
        let data = try Data(contentsOf: repo.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["CFBundleIconFile"] as? String == "AppIcon")
    }

    @Test("The icon file exists and is a real .icns with a 1024 px image")
    func icnsExists() throws {
        let data = try Data(contentsOf: repo.appendingPathComponent("Resources/AppIcon.icns"))
        #expect(data.prefix(4) == Data("icns".utf8))
        #expect(data.range(of: Data("ic10".utf8)) != nil, "512@2x (1024 px) entry")
        #expect(data.range(of: Data("ic07".utf8)) != nil, "128 px entry")
    }

    @Test("The build script copies the icon into the app")
    func buildCopiesIcon() throws {
        let script = try String(contentsOf: repo.appendingPathComponent("scripts/build-app.sh"), encoding: .utf8)
        #expect(script.contains(#"cp "$repo/Resources/AppIcon.icns" "$app/Contents/Resources/AppIcon.icns""#))
    }
}
