import Foundation
import Testing
@testable import LidlessCore

@Suite("lidless CLI")
struct CLITests {

    /// A temp folder holding a fake (executable) bridge and a settings path.
    final class Sandbox {
        let url: URL
        let bridge: String
        let settings: String
        init() throws {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("llc-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            bridge = url.appendingPathComponent("lidless-bridge").path
            settings = url.appendingPathComponent("claude/settings.json").path
            FileManager.default.createFile(atPath: bridge, contents: Data("#!/bin/sh\n".utf8),
                                           attributes: [.posixPermissions: 0o755])
        }
        deinit { try? FileManager.default.removeItem(at: url) }

        func run(_ args: String...) -> CLIResult {
            LidlessCLI.run(arguments: args, environment: [:], homeDirectory: url.path,
                           executablePath: url.appendingPathComponent("lidless").path)
        }
    }

    @Test("No arguments or --help prints usage", arguments: [[], ["--help"], ["help"]])
    func help(args: [String]) {
        let r = LidlessCLI.run(arguments: args, environment: [:], homeDirectory: "/x", executablePath: "/x/lidless")
        #expect(r.exitCode == 0)
        #expect(r.stdout.contains("lidless hooks install"))
    }

    @Test("Unknown commands are a usage error (exit 2)", arguments: [["nope"], ["hooks"], ["hooks", "explode"]])
    func unknown(args: [String]) {
        let r = LidlessCLI.run(arguments: args, environment: [:], homeDirectory: "/x", executablePath: "/x/lidless")
        #expect(r.exitCode == 2)
        #expect(!r.stderr.isEmpty)
    }

    @Test("--version")
    func version() {
        let r = LidlessCLI.run(arguments: ["--version"], environment: [:], homeDirectory: "/x", executablePath: "/x/lidless")
        #expect(r.stdout == "lidless \(Lidless.version)\n")
    }

    @Test("install uses the bridge next to the lidless binary by default")
    func installDefaultBridge() throws {
        let box = try Sandbox()
        let r = box.run("hooks", "install", "--settings", box.settings)
        #expect(r.exitCode == 0, "\(r.stderr)")
        #expect(r.stdout.contains("Installed"))
        #expect(try String(contentsOfFile: box.settings, encoding: .utf8).contains(box.bridge))
    }

    @Test("install, then install again, reports already installed")
    func installTwice() throws {
        let box = try Sandbox()
        _ = box.run("hooks", "install", "--settings", box.settings)
        let r = box.run("hooks", "install", "--settings", box.settings)
        #expect(r.exitCode == 0)
        #expect(r.stdout.contains("Already installed"))
    }

    @Test("install refuses a bridge that doesn't exist")
    func missingBridge() throws {
        let box = try Sandbox()
        let r = box.run("hooks", "install", "--settings", box.settings, "--bridge", "/nope/lidless-bridge")
        #expect(r.exitCode == 1)
        #expect(r.stderr.contains("/nope/lidless-bridge"))
        #expect(!FileManager.default.fileExists(atPath: box.settings))
    }

    @Test("install refuses a broken settings file and says why")
    func brokenSettings() throws {
        let box = try Sandbox()
        try FileManager.default.createDirectory(atPath: (box.settings as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try "{oops".write(toFile: box.settings, atomically: true, encoding: .utf8)
        let r = box.run("hooks", "install", "--settings", box.settings)
        #expect(r.exitCode == 1)
        #expect(r.stderr.contains("not valid JSON"))
    }

    @Test("status reflects install and uninstall")
    func status() throws {
        let box = try Sandbox()
        #expect(box.run("hooks", "status", "--settings", box.settings).stdout.contains("Not installed"))
        _ = box.run("hooks", "install", "--settings", box.settings)
        #expect(box.run("hooks", "status", "--settings", box.settings).stdout.contains("Installed"))
        let r = box.run("hooks", "uninstall", "--settings", box.settings)
        #expect(r.exitCode == 0)
        #expect(r.stdout.contains("Removed"))
        #expect(box.run("hooks", "status", "--settings", box.settings).stdout.contains("Not installed"))
    }

    @Test("Default settings path honours CLAUDE_CONFIG_DIR")
    func configDir() throws {
        let box = try Sandbox()
        let cfg = box.url.appendingPathComponent("cfg").path
        let r = LidlessCLI.run(arguments: ["hooks", "install"], environment: ["CLAUDE_CONFIG_DIR": cfg],
                               homeDirectory: box.url.path,
                               executablePath: box.url.appendingPathComponent("lidless").path)
        #expect(r.exitCode == 0, "\(r.stderr)")
        #expect(FileManager.default.fileExists(atPath: cfg + "/settings.json"))
    }
}
