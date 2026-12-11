import Foundation
import Testing
@testable import OvernightCore

@Suite("Codex hook installer")
struct CodexHookInstallerTests {
    private let bridge = "/Applications/Overnight.app/Contents/Helpers/overnight-bridge"

    private func json(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
    private func entry(_ root: [String: Any], _ event: String) throws -> [String: Any] {
        let hooks = try #require(root["hooks"] as? [String: Any])
        let groups = try #require(hooks[event] as? [[String: Any]])
        let entries = try #require(groups.last?["hooks"] as? [[String: Any]])
        return try #require(entries.first)
    }

    @Test("Codex gets its own events, with the bridge told it's Codex")
    func install() throws {
        let root = try json(HookInstaller.install(into: nil, bridgePath: bridge, target: .codex))
        let hooks = try #require(root["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == Set(HookTarget.codex.events))
        #expect(!HookTarget.codex.events.contains("Notification"))
        #expect(try entry(root, "Stop")["command"] as? String == bridge + " --agent codex")
        #expect(try entry(root, "Stop")["type"] as? String == "command")
    }

    @Test("Timeouts fit Codex's limits: approvals wait, SessionEnd stays within 3 s")
    func timeouts() throws {
        let root = try json(HookInstaller.install(into: nil, bridgePath: bridge, target: .codex))
        #expect(try entry(root, "PermissionRequest")["timeout"] as? Int == 600)
        #expect(try entry(root, "SessionEnd")["timeout"] as? Int == 3)
        #expect(try entry(root, "PreToolUse")["timeout"] as? Int == 10)
    }

    @Test("Tool events match every tool; the others have no matcher")
    func matchers() throws {
        let root = try json(HookInstaller.install(into: nil, bridgePath: bridge, target: .codex))
        let hooks = try #require(root["hooks"] as? [String: Any])
        for event in HookTarget.codex.events {
            let group = try #require((hooks[event] as? [[String: Any]])?.last)
            let tool = ["PreToolUse", "PermissionRequest", "PostToolUse"].contains(event)
            #expect((group["matcher"] as? String) == (tool ? "*" : nil), "\(event)")
        }
    }

    @Test("The user's own Codex hooks stay; uninstall removes only ours")
    func merge() throws {
        let mine = Data(#"{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}]},"x":1}"#.utf8)
        let installed = try HookInstaller.install(into: mine, bridgePath: bridge, target: .codex)
        #expect(try HookInstaller.status(of: installed, bridgePath: bridge, target: .codex) == .installed)
        let removed = try json(HookInstaller.uninstall(from: installed))
        #expect(NSDictionary(dictionary: removed).isEqual(to: try json(mine)))
    }

    @Test("Claude-style hooks in the Codex file count as needing an update")
    func wrongTarget() throws {
        let claudeStyle = try HookInstaller.install(into: nil, bridgePath: bridge, target: .claude)
        #expect(try HookInstaller.status(of: claudeStyle, bridgePath: bridge, target: .codex) == .needsUpdate)
        #expect(try HookInstaller.status(of: claudeStyle, bridgePath: bridge, target: .claude) == .installed)
    }

    @Test("Claude's install is unchanged by the Codex work")
    func claudeUnchanged() throws {
        #expect(try HookInstaller.install(into: nil, bridgePath: bridge)
                == HookInstaller.install(into: nil, bridgePath: bridge, target: .claude))
        #expect(HookTarget.claude.events == HookInstaller.events)
        let root = try json(HookInstaller.install(into: nil, bridgePath: bridge))
        #expect(try entry(root, "Stop")["command"] as? String == bridge)
    }

    @Test("Codex's file lives in CODEX_HOME, else ~/.codex")
    func path() {
        #expect(ClaudeSettingsFile.codexHooksPath(environment: [:], homeDirectory: "/Users/me") == "/Users/me/.codex/hooks.json")
        #expect(ClaudeSettingsFile.codexHooksPath(environment: ["CODEX_HOME": "/x/codex"], homeDirectory: "/Users/me")
                == "/x/codex/hooks.json")
    }
}
