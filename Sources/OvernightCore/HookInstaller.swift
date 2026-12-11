import Foundation

public enum HookInstallerError: Error, Equatable, Sendable {
    /// Not valid JSON. We never overwrite a file we can't read.
    case invalidJSON
    /// Valid JSON, but the top level (or `hooks`, or an event's list) isn't the shape Claude Code uses.
    case unexpectedShape(String)
    case bridgePathNotAbsolute
    /// We quote with single quotes, so a path containing one can't be quoted safely.
    case bridgePathHasQuote
}

public enum HookInstallStatus: Equatable, Sendable {
    case notInstalled
    case installed
    /// Some of our hooks are there, but missing, outdated or pointing at another bridge.
    case needsUpdate
}

/// Which agent's hook file is being edited. Both use the same JSON shape.
public enum HookTarget: Equatable, Sendable {
    case claude, codex

    public var events: [String] {
        switch self {
        case .claude: HookInstaller.events
        // Codex has no Notification event.
        case .codex: ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
                      "PostToolUse", "Stop", "SessionEnd"]
        }
    }

    /// Seconds the agent waits for the hook.
    public func timeout(for event: String) -> Int {
        if event == "PermissionRequest" { return HookInstaller.approvalHookTimeout }
        // Codex allows SessionEnd at most 3 s.
        if self == .codex, event == "SessionEnd" { return 3 }
        return HookInstaller.eventHookTimeout
    }

    /// Extra arguments so the bridge knows who's calling.
    var bridgeArguments: String {
        switch self {
        case .claude: ""
        case .codex: " --agent codex"
        }
    }
}

/// Adds and removes `overnight-bridge` in Claude Code's settings JSON (`~/.claude/settings.json`).
/// Pure: data in, data out. Only our own hook entries are ever touched.
public enum HookInstaller {
    /// Every event the app listens to. Lifecycle events feed the session tracker;
    /// PermissionRequest (only sent when Claude would ask you) is where phone approvals happen.
    public static let events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest",
                                "PostToolUse", "Notification", "Stop", "SessionEnd"]
    /// Events whose matcher is a tool name.
    static let toolEvents: Set<String> = ["PreToolUse", "PermissionRequest", "PostToolUse"]

    /// Seconds Claude Code waits for the hook. Must stay above `BridgeConfig` timeouts.
    public static let approvalHookTimeout = 600
    public static let eventHookTimeout = 10

    static let bridgeName = "overnight-bridge"
    /// Overnight was called Lidless: its old hooks are ours too, so updates replace them.
    static let legacyBridgeNames: Set<String> = ["lidless-bridge"]

    // MARK: - Commands

    public static func command(forBridge path: String) throws -> String {
        guard path.hasPrefix("/") else { throw HookInstallerError.bridgePathNotAbsolute }
        guard !path.contains("'") else { throw HookInstallerError.bridgePathHasQuote }
        let plain = path.allSatisfy { $0.isLetter || $0.isNumber || "/._-+".contains($0) }
        return plain ? path : "'\(path)'"
    }

    /// True when the program a hook command runs is a `overnight-bridge`.
    static func isOvernightCommand(_ command: String) -> Bool {
        let trimmed = command.drop { $0.isWhitespace }
        let program: Substring
        if trimmed.first == "'" {
            let rest = trimmed.dropFirst()
            guard let end = rest.firstIndex(of: "'") else { return false }
            program = rest[..<end]
        } else {
            program = trimmed.prefix { !$0.isWhitespace }
        }
        let name = (String(program) as NSString).lastPathComponent
        return name == bridgeName || legacyBridgeNames.contains(name)
    }

    // MARK: - Public operations

    public static func install(into settings: Data?, bridgePath: String, target: HookTarget = .claude) throws -> Data {
        let command = try command(forBridge: bridgePath) + target.bridgeArguments
        var root = try parse(settings)
        var hooks = try removingOurs(from: root)

        for event in target.events {
            var group: [String: Any] = ["hooks": [[
                "type": "command",
                "command": command,
                "timeout": target.timeout(for: event),
            ]]]
            if toolEvents.contains(event) { group["matcher"] = "*" }
            hooks[event] = (hooks[event] as? [Any] ?? []) + [group]
        }
        root["hooks"] = hooks
        return try serialize(root)
    }

    public static func uninstall(from settings: Data) throws -> Data {
        var root = try parse(settings)
        guard root["hooks"] != nil else { return try serialize(root) }
        let hooks = try removingOurs(from: root)
        root["hooks"] = hooks.isEmpty ? nil : hooks
        return try serialize(root)
    }

    public static func status(of settings: Data?, bridgePath: String,
                              target: HookTarget = .claude) throws -> HookInstallStatus {
        let root = try parse(settings)
        guard containsOurs(root) else { return .notInstalled }
        let reinstalled = try parse(install(into: settings, bridgePath: bridgePath, target: target))
        return NSDictionary(dictionary: root).isEqual(to: reinstalled) ? .installed : .needsUpdate
    }

    // MARK: - Helpers

    private static func parse(_ data: Data?) throws -> [String: Any] {
        guard let data, data.contains(where: { !" \t\r\n".utf8.contains($0) }) else { return [:] }
        guard let json = try? JSONSerialization.jsonObject(with: data) else { throw HookInstallerError.invalidJSON }
        guard let root = json as? [String: Any] else { throw HookInstallerError.unexpectedShape("top level") }
        return root
    }

    private static func serialize(_ root: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: root,
                                              options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(UInt8(ascii: "\n"))
        return data
    }

    /// The `hooks` object with every overnight entry removed. Groups, events and the
    /// `hooks` key are dropped only when *we* emptied them; the user's own empties stay.
    private static func removingOurs(from root: [String: Any]) throws -> [String: Any] {
        guard let rawHooks = root["hooks"] else { return [:] }
        guard var hooks = rawHooks as? [String: Any] else { throw HookInstallerError.unexpectedShape("hooks") }

        for (event, rawGroups) in hooks {
            guard let groups = rawGroups as? [Any] else { throw HookInstallerError.unexpectedShape("hooks.\(event)") }
            var kept: [Any] = []
            var removedAny = false
            for rawGroup in groups {
                guard var group = rawGroup as? [String: Any], let entries = group["hooks"] as? [Any] else {
                    kept.append(rawGroup)   // not ours to judge
                    continue
                }
                let remaining = entries.filter { !isOurs($0) }
                if remaining.count == entries.count { kept.append(rawGroup); continue }
                removedAny = true
                if !remaining.isEmpty {
                    group["hooks"] = remaining
                    kept.append(group)
                }
            }
            if removedAny { hooks[event] = kept.isEmpty ? nil : kept }
        }
        return hooks
    }

    private static func isOurs(_ entry: Any) -> Bool {
        guard let entry = entry as? [String: Any], let command = entry["command"] as? String else { return false }
        return isOvernightCommand(command)
    }

    private static func containsOurs(_ root: [String: Any]) -> Bool {
        guard let hooks = root["hooks"] as? [String: Any] else { return false }
        return hooks.values.contains { groups in
            (groups as? [Any] ?? []).contains { group in
                ((group as? [String: Any])?["hooks"] as? [Any] ?? []).contains(where: isOurs)
            }
        }
    }
}
