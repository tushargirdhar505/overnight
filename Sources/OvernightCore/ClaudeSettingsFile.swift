import Foundation

public enum SettingsFileChange: Equatable, Sendable {
    case unchanged
    /// `backup` is where the previous contents were saved (nil when there was no file).
    case updated(backup: String?)
}

/// An agent's hook file (Claude Code's settings.json, or Codex's hooks.json), edited safely:
/// atomic replace, backup first, symlinks followed, permissions kept, untouched when nothing changes.
public struct ClaudeSettingsFile: Sendable {
    public static let backupSuffix = ".overnight-backup"
    public let path: String
    public let target: HookTarget

    public init(path: String, target: HookTarget = .claude) {
        self.path = path
        self.target = target
    }

    /// Codex's user-level hooks file: `$CODEX_HOME/hooks.json`, else `~/.codex/hooks.json`.
    public static func codexHooksPath(environment: [String: String], homeDirectory: String) -> String {
        if let dir = environment["CODEX_HOME"], !dir.isEmpty {
            return (dir as NSString).appendingPathComponent("hooks.json")
        }
        return homeDirectory + "/.codex/hooks.json"
    }

    public static func defaultPath(environment: [String: String], homeDirectory: String) -> String {
        if let dir = environment["CLAUDE_CONFIG_DIR"], !dir.isEmpty {
            return (dir as NSString).appendingPathComponent("settings.json")
        }
        return homeDirectory + "/.claude/settings.json"
    }

    public func installHooks(bridgePath: String) throws -> SettingsFileChange {
        try update { try HookInstaller.install(into: $0, bridgePath: bridgePath, target: target) }
    }

    public func uninstallHooks() throws -> SettingsFileChange {
        try update { old in
            guard let old else { return nil }
            return try HookInstaller.uninstall(from: old)
        }
    }

    public func status(bridgePath: String) throws -> HookInstallStatus {
        try HookInstaller.status(of: read(), bridgePath: bridgePath, target: target)
    }

    // MARK: - File handling

    private func read() throws -> Data? {
        let target = try resolvedPath()
        guard FileManager.default.fileExists(atPath: target) else { return nil }
        return try Data(contentsOf: URL(fileURLWithPath: target))
    }

    /// `transform` returns the new contents, or nil to leave the file alone.
    private func update(_ transform: (Data?) throws -> Data?) throws -> SettingsFileChange {
        let target = try resolvedPath()
        let old = try read()
        guard let new = try transform(old), !Self.sameJSON(old, new) else { return .unchanged }

        var backup: String?
        var mode: mode_t = 0o600
        if let old {
            backup = path + Self.backupSuffix
            try Self.atomicWrite(old, to: backup!, mode: 0o600)
            if let perms = try FileManager.default.attributesOfItem(atPath: target)[.posixPermissions] as? Int {
                mode = mode_t(perms)
            }
        } else {
            try FileManager.default.createDirectory(atPath: (target as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        try Self.atomicWrite(new, to: target, mode: mode)
        return .updated(backup: backup)
    }

    /// Follows symlinks (dotfiles setups) so we replace the real file, not the link.
    private func resolvedPath() throws -> String {
        var current = path
        for _ in 0..<16 {
            guard let type = try? FileManager.default.attributesOfItem(atPath: current)[.type] as? FileAttributeType,
                  type == .typeSymbolicLink else { return current }
            let destination = try FileManager.default.destinationOfSymbolicLink(atPath: current)
            current = destination.hasPrefix("/") ? destination
                : ((current as NSString).deletingLastPathComponent as NSString).appendingPathComponent(destination)
        }
        throw CocoaError(.fileReadUnknown)   // symlink loop
    }

    private static func sameJSON(_ a: Data?, _ b: Data) -> Bool {
        guard let a, let x = try? JSONSerialization.jsonObject(with: a) as? NSDictionary,
              let y = try? JSONSerialization.jsonObject(with: b) as? NSDictionary else { return false }
        return x == y
    }

    /// Write to a temp file in the same folder, flush, then rename over the target:
    /// readers see either the old file or the new one, never half of it.
    static func atomicWrite(_ data: Data, to path: String, mode: mode_t) throws {
        let temp = path + ".tmp-\(UUID().uuidString.prefix(8))"
        let fd = open(temp, O_WRONLY | O_CREAT | O_EXCL, mode)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var ok = false
        defer { if !ok { unlink(temp) } }

        let written = data.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
        let synced = fsync(fd) == 0
        fchmod(fd, mode)   // open()'s mode is reduced by umask
        close(fd)
        guard written == data.count, synced else { throw POSIXError(.EIO) }
        guard rename(temp, path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        ok = true
    }
}
