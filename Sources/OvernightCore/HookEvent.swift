import Foundation

/// Which moment in an agent session a hook fired for.
public enum HookEventKind: Equatable, Sendable {
    case sessionStart
    case userPromptSubmit
    case preToolUse
    /// Claude Code is about to ask the user for permission (only then, not on every tool call).
    case permissionRequest
    case postToolUse
    case notification
    case stop
    case sessionEnd
    /// An event name we don't know yet (newer agent versions). Kept so we never reject input.
    case other(String)

    public init(name: String) {
        switch name {
        case "SessionStart": self = .sessionStart
        case "UserPromptSubmit": self = .userPromptSubmit
        case "PreToolUse": self = .preToolUse
        case "PermissionRequest": self = .permissionRequest
        case "PostToolUse": self = .postToolUse
        case "Notification": self = .notification
        case "Stop": self = .stop
        case "SessionEnd": self = .sessionEnd
        default: self = .other(name)
        }
    }
}

public enum HookEventParseError: Error, Equatable {
    case invalidJSON
    case missingField(String)
}

/// The parts of a Claude Code hook payload that Overnight cares about.
/// Parsing is deliberately lenient: unknown or oddly-typed fields are ignored,
/// and only `session_id` and `hook_event_name` are required.
public struct HookEvent: Equatable, Sendable {
    public let kind: HookEventKind
    public let sessionID: String
    public let cwd: String?
    public let permissionMode: String?
    public let toolName: String?
    public let command: String?
    public let filePath: String?
    public let durationMs: Int?
    public let source: String?
    public let reason: String?
    /// `tool_input` as compact JSON with sorted keys, for showing on the phone.
    public let toolInputJSON: String?
    /// Stop: what Claude last said.
    public let lastMessage: String?
    /// Notification: its text and type (`permission_prompt`, `idle_prompt`, …).
    public let message: String?
    public let notificationType: String?
    /// Stop: how many background tasks (shell commands, subagents, …) are still in flight.
    /// nil when Claude Code doesn't send the field.
    public let backgroundTaskCount: Int?
    /// Which agent sent it (set by the bridge for Codex).
    public var agent: AgentKind = .claude
    /// The session's name for people: its folder, with "Codex · " for Codex.
    public var label: String? { agent.label(cwd: cwd) }

    public static func parse(_ data: Data) throws -> HookEvent {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let json = object as? [String: Any] else {
            throw HookEventParseError.invalidJSON
        }
        guard let sessionID = json["session_id"] as? String, !sessionID.isEmpty else {
            throw HookEventParseError.missingField("session_id")
        }
        guard let eventName = json["hook_event_name"] as? String, !eventName.isEmpty else {
            throw HookEventParseError.missingField("hook_event_name")
        }
        let toolInput = json["tool_input"] as? [String: Any]

        var event = HookEvent(
            kind: HookEventKind(name: eventName),
            sessionID: sessionID,
            cwd: json["cwd"] as? String,
            permissionMode: json["permission_mode"] as? String,
            toolName: json["tool_name"] as? String,
            command: toolInput?["command"] as? String,
            filePath: toolInput?["file_path"] as? String,
            durationMs: integer(json["duration_ms"]),
            source: json["source"] as? String,
            reason: json["reason"] as? String,
            toolInputJSON: toolInput.flatMap(compactJSON),
            lastMessage: json["last_assistant_message"] as? String,
            message: json["message"] as? String,
            notificationType: json["notification_type"] as? String,
            backgroundTaskCount: (json["background_tasks"] as? [Any])?.count
        )
        event.agent = (json[AgentKind.payloadKey] as? String).flatMap(AgentKind.init(rawValue:)) ?? .claude
        return event
    }

    private static func compactJSON(_ object: [String: Any]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: object,
                                                     options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// JSONSerialization returns numbers as NSNumber; booleans are NSNumber too, so exclude them.
    private static func integer(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.intValue
    }
}
