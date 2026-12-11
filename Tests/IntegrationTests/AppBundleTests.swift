import Foundation
import Testing
@testable import OvernightCore

/// Builds a real Overnight.app with scripts/build-app.sh (ad-hoc signed: no keychain needed)
/// from the binaries this test run already built, then inspects it.
@Suite("Integration: Overnight.app bundle", .serialized)
struct AppBundleTests {

    static let repo = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    static let products = BridgeBinaryTests.binary.deletingLastPathComponent()

    /// Built once for the whole suite.
    static let built: Result<URL, Error> = {
        do {
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("lla-\(UUID().uuidString.prefix(8))")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = [repo.appendingPathComponent("scripts/build-app.sh").path,
                                 "--identity", "-", "--products", products.path, "--output", out.path]
            let log = Pipe()
            process.standardOutput = log
            process.standardError = log
            try process.run()
            let text = String(decoding: log.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw BuildFailed(log: text) }
            return .success(out.appendingPathComponent("Overnight.app"))
        } catch { return .failure(error) }
    }()
    struct BuildFailed: Error { let log: String }

    private func app() throws -> URL { try Self.built.get() }

    private func run(_ path: String, _ args: [String]) throws -> (out: String, code: Int32) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        try p.run()
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        return (out, p.terminationStatus)
    }

    @Test("Has the layout launchd and SMAppService expect")
    func layout() throws {
        let app = try app()
        for path in ["Contents/Info.plist", "Contents/MacOS/Overnight", "Contents/MacOS/overnight-helper",
                     "Contents/Helpers/overnight-bridge", "Contents/Helpers/overnight",
                     "Contents/Library/LaunchDaemons/tech.tushargirdhar.overnight.helper.plist"] {
            #expect(FileManager.default.fileExists(atPath: app.appendingPathComponent(path).path), "\(path)")
        }
    }

    @Test("Whole bundle passes a strict signature check")
    func signature() throws {
        let r = try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--verbose=1", try app().path])
        #expect(r.code == 0, "\(r.out)")
    }

    @Test("Each program is signed with its own identifier and the hardened runtime", arguments: [
        ("", "tech.tushargirdhar.overnight"),
        ("Contents/MacOS/overnight-helper", "tech.tushargirdhar.overnight.helper"),
        ("Contents/Helpers/overnight-bridge", "tech.tushargirdhar.overnight.bridge"),
        ("Contents/Helpers/overnight", "tech.tushargirdhar.overnight.cli"),
    ])
    func identifiers(path: String, identifier: String) throws {
        let target = path.isEmpty ? try app().path : try app().appendingPathComponent(path).path
        let r = try run("/usr/bin/codesign", ["-dv", target])
        #expect(r.out.contains("Identifier=\(identifier)\n"))
        #expect(r.out.contains("runtime"), "hardened runtime flag")
    }

    @Test("The app runs from inside the bundle and asks macOS about the helper (read-only)")
    func appRunsInBundle() throws {
        // Before the first registration macOS reports "not found" whether or not the plist is
        // there, so this can't prove the plist is found; installing for real does.
        let r = try run(try app().appendingPathComponent("Contents/MacOS/Overnight").path, ["helper", "status"])
        #expect(r.code == 0)
        #expect(r.out.hasPrefix("Helper: "), "\(r.out)")
    }

    @Test("The bundled CLI works from inside the app")
    func bundledCLI() throws {
        let r = try run(try app().appendingPathComponent("Contents/Helpers/overnight").path, ["--version"])
        #expect(r.out == "overnight \(Overnight.version)\n")
    }

    @Test("App and CLI don't collide (macOS file names ignore case: Overnight == overnight)")
    func noCaseCollision() throws {
        let r = try run(try app().appendingPathComponent("Contents/MacOS/Overnight").path, ["--help"])
        #expect(r.out.contains("helper install"))
    }

    @Test("Refuses to build without an identity")
    func needsIdentity() throws {
        let r = try run("/bin/bash", [Self.repo.appendingPathComponent("scripts/build-app.sh").path,
                                       "--products", Self.products.path, "--output", "/tmp/never"])
        #expect(r.code != 0)
        #expect(r.out.contains("--identity"))
    }
}
