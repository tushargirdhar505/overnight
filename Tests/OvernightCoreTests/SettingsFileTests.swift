import Foundation
import Testing
@testable import OvernightCore

@Suite("Claude settings file")
struct SettingsFileTests {

    final class Dir {
        let url: URL
        init() throws {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("lls-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        deinit { try? FileManager.default.removeItem(at: url) }
        func path(_ name: String) -> String { url.appendingPathComponent(name).path }
    }

    private let bridge = "/opt/overnight/overnight-bridge"
    private let fm = FileManager.default

    private func read(_ path: String) throws -> String { try String(contentsOfFile: path, encoding: .utf8) }
    private func mode(_ path: String) throws -> Int {
        try #require(fm.attributesOfItem(atPath: path)[.posixPermissions] as? Int)
    }

    // MARK: - Location

    @Test("Default is ~/.claude/settings.json")
    func defaultPath() {
        #expect(ClaudeSettingsFile.defaultPath(environment: [:], homeDirectory: "/Users/me")
                == "/Users/me/.claude/settings.json")
    }

    @Test("CLAUDE_CONFIG_DIR moves it, like it does for Claude Code")
    func configDir() {
        #expect(ClaudeSettingsFile.defaultPath(environment: ["CLAUDE_CONFIG_DIR": "/cfg"], homeDirectory: "/Users/me")
                == "/cfg/settings.json")
    }

    // MARK: - Install

    @Test("Creates the folder and file when missing, private to the user")
    func createsFile() throws {
        let dir = try Dir()
        let path = dir.path(".claude/settings.json")
        let change = try ClaudeSettingsFile(path: path).installHooks(bridgePath: bridge)
        #expect(change == .updated(backup: nil))
        #expect(try read(path).contains(bridge))
        #expect(try mode(path) == 0o600)
    }

    @Test("Backs up the old file before changing it")
    func backup() throws {
        let dir = try Dir()
        let path = dir.path("settings.json")
        try #"{"model":"opus"}"#.write(toFile: path, atomically: true, encoding: .utf8)

        let change = try ClaudeSettingsFile(path: path).installHooks(bridgePath: bridge)

        let backup = path + ".overnight-backup"
        #expect(change == .updated(backup: backup))
        #expect(try read(backup) == #"{"model":"opus"}"#)
        #expect(try read(path).contains(bridge))
        #expect(try read(path).contains("opus"))
    }

    @Test("Already installed → file is not rewritten")
    func unchanged() throws {
        let dir = try Dir()
        let path = dir.path("settings.json")
        try "{}".write(toFile: path, atomically: true, encoding: .utf8)
        let file = ClaudeSettingsFile(path: path)
        _ = try file.installHooks(bridgePath: bridge)
        let before = try read(path)
        try fm.removeItem(atPath: path + ".overnight-backup")   // would come back if we rewrote

        #expect(try file.installHooks(bridgePath: bridge) == .unchanged)
        #expect(try read(path) == before)
        #expect(!fm.fileExists(atPath: path + ".overnight-backup"))
    }

    @Test("Keeps the file's permissions")
    func keepsPermissions() throws {
        let dir = try Dir()
        let path = dir.path("settings.json")
        try "{}".write(toFile: path, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o640], ofItemAtPath: path)

        _ = try ClaudeSettingsFile(path: path).installHooks(bridgePath: bridge)
        #expect(try mode(path) == 0o640)
    }

    @Test("A symlinked settings file (dotfiles repo) is updated through the link")
    func followsSymlink() throws {
        let dir = try Dir()
        let real = dir.path("dotfiles-settings.json")
        let link = dir.path("settings.json")
        try "{}".write(toFile: real, atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(atPath: link, withDestinationPath: real)

        _ = try ClaudeSettingsFile(path: link).installHooks(bridgePath: bridge)

        #expect(try fm.destinationOfSymbolicLink(atPath: link) == real)   // still a link
        #expect(try read(real).contains(bridge))
    }

    @Test("A broken settings file is left exactly as it was")
    func brokenFile() throws {
        let dir = try Dir()
        let path = dir.path("settings.json")
        try "{oops".write(toFile: path, atomically: true, encoding: .utf8)

        #expect(throws: HookInstallerError.invalidJSON) {
            try ClaudeSettingsFile(path: path).installHooks(bridgePath: bridge)
        }
        #expect(try read(path) == "{oops")
        #expect(!fm.fileExists(atPath: path + ".overnight-backup"))
    }

    // MARK: - Uninstall & status

    @Test("Uninstall with no settings file does nothing")
    func uninstallMissing() throws {
        let dir = try Dir()
        let path = dir.path("settings.json")
        #expect(try ClaudeSettingsFile(path: path).uninstallHooks() == .unchanged)
        #expect(!fm.fileExists(atPath: path))
    }

    @Test("Install → status → uninstall → status")
    func lifecycle() throws {
        let dir = try Dir()
        let path = dir.path("settings.json")
        try #"{"model":"opus"}"#.write(toFile: path, atomically: true, encoding: .utf8)
        let file = ClaudeSettingsFile(path: path)

        #expect(try file.status(bridgePath: bridge) == .notInstalled)
        _ = try file.installHooks(bridgePath: bridge)
        #expect(try file.status(bridgePath: bridge) == .installed)
        #expect(try file.uninstallHooks() == .updated(backup: path + ".overnight-backup"))
        #expect(try file.status(bridgePath: bridge) == .notInstalled)
        #expect(try read(path).contains("opus"))
    }

    @Test("Atomic write sets the exact mode, whatever the umask")
    func exactMode() throws {
        let dir = try Dir()
        let path = dir.path("f.json")
        try ClaudeSettingsFile.atomicWrite(Data("{}".utf8), to: path, mode: 0o666)   // umask 022 would give 0644
        #expect(try mode(path) == 0o666)
    }

    @Test("No temp files are left in the folder")
    func noLeftovers() throws {
        let dir = try Dir()
        let path = dir.path("settings.json")
        try "{}".write(toFile: path, atomically: true, encoding: .utf8)
        _ = try ClaudeSettingsFile(path: path).installHooks(bridgePath: bridge)
        #expect(Set(try fm.contentsOfDirectory(atPath: dir.url.path)) == ["settings.json", "settings.json.overnight-backup"])
    }
}
