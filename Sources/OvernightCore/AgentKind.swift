import Foundation

/// Which coding agent a hook event came from. The bridge tags Codex events
/// (`--agent codex` → `"overnight_agent":"codex"` in the payload); untagged events are Claude Code.
public enum AgentKind: String, Equatable, Sendable, CaseIterable {
    case claude, codex

    public static let payloadKey = "overnight_agent"

    public var displayName: String {
        switch self {
        case .claude: "Claude Code"
        case .codex: "Codex"
        }
    }

    /// How a session is named in the menu and on the phone: the folder for Claude
    /// (as before), "Codex · folder" for Codex.
    public func label(cwd: String?) -> String? {
        let folder = cwd.map { URL(fileURLWithPath: $0).lastPathComponent }
        switch self {
        case .claude: return folder
        case .codex: return folder.map { "Codex · " + $0 } ?? "Codex"
        }
    }
}
