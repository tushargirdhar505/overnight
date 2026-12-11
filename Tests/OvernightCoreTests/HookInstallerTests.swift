import Foundation
import Testing
@testable import OvernightCore

@Suite("Hook installer (settings JSON)")
struct HookInstallerTests {

    private let bridge = "/Applications/Overnight.app/Contents/MacOS/overnight-bridge"

    private func object(_ data: Data) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func data(_ json: String) -> Data { Data(json.utf8) }

    /// All hook commands registered for one event, flattened across matcher groups.
    private func commands(_ settings: [String: Any], _ event: String) -> [[String: Any]] {
        let groups = (settings["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
        return groups.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
    }

    // MARK: - Command string

    @Test("Plain paths are used as-is")
    func plainCommand() throws {
        #expect(try HookInstaller.command(forBridge: bridge) == bridge)
    }

    @Test("Paths with spaces are single-quoted for the shell")
    func quotedCommand() throws {
        let path = "/Users/me/Library/Application Support/Overnight/overnight-bridge"
        #expect(try HookInstaller.command(forBridge: path) == "'\(path)'")
    }

    @Test("Bad bridge paths are refused", arguments: ["overnight-bridge", "", "/tmp/it's/overnight-bridge"])
    func badBridgePath(path: String) {
        #expect(throws: HookInstallerError.self) { try HookInstaller.command(forBridge: path) }
    }

    @Test("Recognises our own commands, and only ours", arguments: [
        ("/a/b/overnight-bridge", true),
        ("'/a b/overnight-bridge'", true),
        ("/a/b/overnight-bridge --timeout 5", true),
        ("/a/b/not-overnight-bridge", false),
        ("/a/b/overnight-bridge-old", false),
        ("echo overnight-bridge", false),
        ("~/hook-spy.sh", false),
    ])
    func recognisesOurCommand(command: String, ours: Bool) {
        #expect(HookInstaller.isOvernightCommand(command) == ours)
    }

    // MARK: - Install

    @Test("Installs into a missing settings file")
    func installIntoNothing() throws {
        let result = try object(HookInstaller.install(into: nil, bridgePath: bridge))
        for event in HookInstaller.events {
            let hooks = commands(result, event)
            #expect(hooks.count == 1, "\(event)")
            #expect(hooks.first?["type"] as? String == "command")
            #expect(hooks.first?["command"] as? String == bridge)
        }
    }

    @Test("Covers every event the session tracker needs")
    func eventList() {
        #expect(Set(HookInstaller.events) == ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
                                               "PostToolUse", "Notification", "Stop", "SessionEnd"])
    }

    @Test("Empty or whitespace-only file counts as no settings", arguments: ["", "  \n"])
    func installIntoEmptyFile(contents: String) throws {
        let result = try object(HookInstaller.install(into: data(contents), bridgePath: bridge))
        #expect(commands(result, "Stop").count == 1)
    }

    @Test("PermissionRequest waits up to 600 s (phone approvals); every other event gets 10 s")
    func timeouts() throws {
        let result = try object(HookInstaller.install(into: nil, bridgePath: bridge))
        #expect(commands(result, "PermissionRequest").first?["timeout"] as? Int == 600)
        #expect(commands(result, "PreToolUse").first?["timeout"] as? Int == 10)
        #expect(commands(result, "Stop").first?["timeout"] as? Int == 10)
        // The bridge must always answer before Claude Code gives up on it.
        #expect(BridgeConfig.approvalTimeout < .seconds(HookInstaller.approvalHookTimeout))
        #expect(BridgeConfig.eventTimeout < .seconds(HookInstaller.eventHookTimeout))
    }

    @Test("Tool events match every tool")
    func toolMatcher() throws {
        let result = try object(HookInstaller.install(into: nil, bridgePath: bridge))
        for event in ["PreToolUse", "PermissionRequest", "PostToolUse"] {
            let groups = try #require((result["hooks"] as? [String: Any])?[event] as? [[String: Any]])
            #expect(groups.first?["matcher"] as? String == "*", "\(event)")
        }
    }

    @Test("Keeps every other setting untouched")
    func keepsOtherSettings() throws {
        let before = #"{"model":"opus","permissions":{"allow":["Bash(ls:*)"]},"cleanupPeriodDays":30,"includeCoAuthoredBy":false}"#
        let result = try object(HookInstaller.install(into: data(before), bridgePath: bridge))
        #expect(result["model"] as? String == "opus")
        #expect((result["permissions"] as? [String: Any])?["allow"] as? [String] == ["Bash(ls:*)"])
        #expect(result["cleanupPeriodDays"] as? Int == 30)
        #expect(result["includeCoAuthoredBy"] as? Bool == false)
    }

    @Test("Keeps the user's own hooks, for the same and other events")
    func keepsOtherHooks() throws {
        let before = #"""
        {"hooks":{
          "PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"~/guard.sh"}]}],
          "PreCompact":[{"hooks":[{"type":"command","command":"~/compact.sh"}]}]
        }}
        """#
        let result = try object(HookInstaller.install(into: data(before), bridgePath: bridge))
        let pre = commands(result, "PreToolUse").compactMap { $0["command"] as? String }
        #expect(pre.contains("~/guard.sh"))
        #expect(pre.contains(bridge))
        #expect(commands(result, "PreCompact").first?["command"] as? String == "~/compact.sh")
    }

    @Test("Installing twice changes nothing")
    func idempotent() throws {
        let once = try HookInstaller.install(into: nil, bridgePath: bridge)
        let twice = try HookInstaller.install(into: once, bridgePath: bridge)
        #expect(try NSDictionary(dictionary: object(once)) == NSDictionary(dictionary: object(twice)))
        #expect(commands(try object(twice), "Stop").count == 1)
    }

    @Test("Reinstalling from a new location replaces the old bridge")
    func moveBridge() throws {
        let old = try HookInstaller.install(into: nil, bridgePath: "/old/place/overnight-bridge")
        let result = try object(HookInstaller.install(into: old, bridgePath: bridge))
        #expect(commands(result, "PreToolUse").compactMap { $0["command"] as? String } == [bridge])
    }

    @Test("Refuses to touch a file it can't understand", arguments: [
        "{not json", "[]", "42", #"{"hooks":[]}"#, #"{"hooks":{"Stop":{}}}"#,
    ])
    func refusesBadSettings(contents: String) {
        #expect(throws: HookInstallerError.self) {
            try HookInstaller.install(into: data(contents), bridgePath: bridge)
        }
    }

    @Test("Hook groups in shapes we don't know are kept as they are")
    func keepsUnknownGroups() throws {
        let before = #"{"hooks":{"Stop":[{"note":"future format"},"just a string"]}}"#
        let result = try object(HookInstaller.install(into: data(before), bridgePath: bridge))
        let groups = try #require((result["hooks"] as? [String: Any])?["Stop"] as? [Any])
        #expect(groups.count == 3)
        #expect((groups[0] as? [String: Any])?["note"] as? String == "future format")
        #expect(groups[1] as? String == "just a string")
    }

    // MARK: - Uninstall

    @Test("Uninstall after install gives back the original settings")
    func roundTrip() throws {
        let before = #"{"model":"opus","hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#
        let installed = try HookInstaller.install(into: data(before), bridgePath: bridge)
        let after = try HookInstaller.uninstall(from: installed)
        #expect(try NSDictionary(dictionary: object(after)) == NSDictionary(dictionary: object(data(before))))
    }

    @Test("Uninstall leaves no empty 'hooks' behind")
    func uninstallCleansUp() throws {
        let installed = try HookInstaller.install(into: data(#"{"model":"opus"}"#), bridgePath: bridge)
        let after = try object(HookInstaller.uninstall(from: installed))
        #expect(after["hooks"] == nil)
        #expect(after["model"] as? String == "opus")
    }

    @Test("Uninstall keeps a user hook that shares a group with ours")
    func uninstallSharedGroup() throws {
        let before = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"},{"type":"command","command":"/x/overnight-bridge"}]}]}}"#
        let after = try object(HookInstaller.uninstall(from: data(before)))
        #expect(commands(after, "Stop").compactMap { $0["command"] as? String } == ["say done"])
    }

    @Test("Uninstall when nothing is installed changes nothing")
    func uninstallNothing() throws {
        let before = #"{"model":"opus"}"#
        let after = try HookInstaller.uninstall(from: data(before))
        #expect(try NSDictionary(dictionary: object(after)) == NSDictionary(dictionary: object(data(before))))
    }

    // MARK: - Status

    @Test("Status: not installed, installed, needs update")
    func status() throws {
        #expect(try HookInstaller.status(of: nil, bridgePath: bridge) == .notInstalled)
        #expect(try HookInstaller.status(of: data(#"{"model":"x"}"#), bridgePath: bridge) == .notInstalled)

        let installed = try HookInstaller.install(into: nil, bridgePath: bridge)
        #expect(try HookInstaller.status(of: installed, bridgePath: bridge) == .installed)
        #expect(try HookInstaller.status(of: installed, bridgePath: "/elsewhere/overnight-bridge") == .needsUpdate)

        // Someone deleted one of our hooks by hand.
        let partial = #"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"\#(bridge)","timeout":10}]}]}}"#
        #expect(try HookInstaller.status(of: data(partial), bridgePath: bridge) == .needsUpdate)
    }
}

@Suite("Hook installer: old Lidless hooks")
struct LegacyHookTests {
    private let bridge = "/Applications/Overnight.app/Contents/Helpers/overnight-bridge"
    private let oldFile = Data(#"""
    {"hooks":{"Stop":[{"hooks":[{"type":"command","command":"/Users/me/lidless/build/Lidless.app/Contents/Helpers/lidless-bridge","timeout":10}]},
                      {"hooks":[{"type":"command","command":"say done"}]}]}}
    """#.utf8)

    @Test("Old lidless-bridge hooks count as ours: status says update")
    func status() throws {
        #expect(try HookInstaller.status(of: oldFile, bridgePath: bridge) == .needsUpdate)
    }

    @Test("Installing replaces the old hooks instead of adding a second set")
    func replace() throws {
        let text = String(data: try HookInstaller.install(into: oldFile, bridgePath: bridge), encoding: .utf8)!
        #expect(!text.contains("lidless-bridge"))
        #expect(text.contains("say done"))
        #expect(try HookInstaller.status(of: Data(text.utf8), bridgePath: bridge) == .installed)
    }

    @Test("Removing also removes old hooks")
    func remove() throws {
        let text = String(data: try HookInstaller.uninstall(from: oldFile), encoding: .utf8)!
        #expect(!text.contains("lidless-bridge"))
        #expect(text.contains("say done"))
    }
}
