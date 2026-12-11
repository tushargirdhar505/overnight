import Foundation

public struct CLIResult: Equatable, Sendable {
    public var stdout = ""
    public var stderr = ""
    public var exitCode: Int32 = 0
}

/// The `overnight` command. Exit codes: 0 ok, 1 failed, 2 usage error.
public enum OvernightCLI {
    public static let usage = """
        Usage:
          overnight hooks install   [--bridge PATH] [--settings PATH]   Add overnight to Claude Code
          overnight hooks uninstall [--settings PATH]                   Remove it again
          overnight hooks status    [--bridge PATH] [--settings PATH]   Show whether it's installed
          overnight --version

        Defaults: the overnight-bridge next to this program, and ~/.claude/settings.json
        (or $CLAUDE_CONFIG_DIR/settings.json).

        """

    public static func run(arguments: [String], environment: [String: String],
                           homeDirectory: String, executablePath: String) -> CLIResult {
        switch arguments.first {
        case nil, "--help", "-h", "help":
            return CLIResult(stdout: usage)
        case "--version":
            return CLIResult(stdout: "overnight \(Overnight.version)\n")
        case "hooks":
            break
        default:
            return usageError("unknown command '\(arguments[0])'")
        }

        guard arguments.count >= 2 else { return usageError("missing hooks subcommand") }
        var bridge = ((executablePath as NSString).deletingLastPathComponent as NSString)
            .appendingPathComponent(HookInstaller.bridgeName)
        var settings = ClaudeSettingsFile.defaultPath(environment: environment, homeDirectory: homeDirectory)

        var rest = arguments.dropFirst(2)
        while let flag = rest.popFirst() {
            guard let value = rest.popFirst(), ["--bridge", "--settings"].contains(flag) else {
                return usageError("unexpected '\(flag)'")
            }
            if flag == "--bridge" { bridge = value } else { settings = value }
        }

        let file = ClaudeSettingsFile(path: settings)
        do {
            switch arguments[1] {
            case "install":
                guard FileManager.default.isExecutableFile(atPath: bridge) else {
                    return failure("no executable overnight-bridge at \(bridge)")
                }
                switch try file.installHooks(bridgePath: bridge) {
                case .unchanged:
                    return CLIResult(stdout: "Already installed in \(settings)\n")
                case .updated(let backup):
                    return CLIResult(stdout: "Installed overnight hooks in \(settings)\n" + backupNote(backup)
                                     + "Restart running Claude Code sessions to pick them up.\n")
                }
            case "uninstall":
                switch try file.uninstallHooks() {
                case .unchanged:
                    return CLIResult(stdout: "Nothing to remove in \(settings)\n")
                case .updated(let backup):
                    return CLIResult(stdout: "Removed overnight hooks from \(settings)\n" + backupNote(backup))
                }
            case "status":
                switch try file.status(bridgePath: bridge) {
                case .installed: return CLIResult(stdout: "Installed (\(bridge))\n")
                case .notInstalled: return CLIResult(stdout: "Not installed\n")
                case .needsUpdate: return CLIResult(stdout: "Needs update: run 'overnight hooks install'\n")
                }
            default:
                return usageError("unknown hooks subcommand '\(arguments[1])'")
            }
        } catch {
            return failure("\(describe(error)) (\(settings))")
        }
    }

    private static func backupNote(_ backup: String?) -> String {
        backup.map { "Previous version saved to \($0)\n" } ?? ""
    }

    private static func usageError(_ message: String) -> CLIResult {
        CLIResult(stderr: "overnight: \(message)\n\n" + usage, exitCode: 2)
    }

    private static func failure(_ message: String) -> CLIResult {
        CLIResult(stderr: "overnight: \(message)\n", exitCode: 1)
    }

    private static func describe(_ error: Error) -> String {
        switch error as? HookInstallerError {
        case .invalidJSON: "settings file is not valid JSON; fix it first, nothing was changed"
        case .unexpectedShape(let part): "unexpected shape at '\(part)' in settings; nothing was changed"
        case .bridgePathNotAbsolute: "bridge path must be absolute"
        case .bridgePathHasQuote: "bridge path must not contain a single quote"
        case nil: error.localizedDescription
        }
    }
}
