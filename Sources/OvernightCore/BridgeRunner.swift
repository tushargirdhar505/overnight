import Foundation

/// Settings for one run of `overnight-bridge`, from flags, environment and defaults.
public struct BridgeConfig: Equatable, Sendable {
    /// PermissionRequest may wait for a tap on the phone. Kept under the 600 s hook timeout
    /// the installer will set, so the bridge always answers before Claude Code gives up.
    public static let approvalTimeout: Duration = .seconds(590)
    /// Every other event is fire-and-forget: never slow the agent down.
    public static let eventTimeout: Duration = .seconds(2)

    public let socketPath: String
    /// `--timeout`, mainly for tests and debugging. Applies to every event.
    public let timeoutOverride: Duration?
    /// `--agent codex` for Codex's hooks; Claude Code otherwise.
    public var agent: AgentKind = .claude

    public static func defaultSocketPath(homeDirectory: String) -> String {
        homeDirectory + "/Library/Application Support/Overnight/bridge.sock"
    }

    /// Never fails: a hook must not break the agent, so bad values fall back to defaults.
    /// Precedence for the socket: `--socket` > `OVERNIGHT_SOCKET` > default.
    public static func resolve(arguments: [String], environment: [String: String],
                               homeDirectory: String) -> BridgeConfig {
        var socket: String?
        var timeout: Duration?
        var agent = AgentKind.claude
        var i = 0
        while i < arguments.count {
            let value = i + 1 < arguments.count ? arguments[i + 1] : nil
            switch arguments[i] {
            case "--socket":
                if let value, !value.isEmpty { socket = value }
                i += 2
            case "--agent":
                if let value, let kind = AgentKind(rawValue: value) { agent = kind }
                i += 2
            case "--timeout":
                if let value, let seconds = Double(value), seconds.isFinite, seconds > 0, seconds <= 3600 {
                    timeout = .milliseconds(Int((seconds * 1000).rounded()))
                }
                i += 2
            default:
                i += 1
            }
        }
        if socket == nil, let env = environment["OVERNIGHT_SOCKET"], !env.isEmpty { socket = env }
        var config = BridgeConfig(socketPath: socket ?? defaultSocketPath(homeDirectory: homeDirectory),
                                  timeoutOverride: timeout)
        config.agent = agent
        return config
    }

    public func timeout(for kind: HookEventKind) -> Duration {
        if let timeoutOverride { return timeoutOverride }
        switch kind {
        case .permissionRequest: return Self.approvalTimeout
        default: return Self.eventTimeout
        }
    }
}

/// Everything `overnight-bridge` does, minus reading stdin and printing.
public enum BridgeRunner {
    public typealias Transport = (_ payload: String, _ socketPath: String, _ timeout: Duration) -> BridgeOutcome

    /// Payloads above this are shrunk. JSON escaping at most doubles the size,
    /// so this always fits inside `BridgeProtocol.maxLineBytes`.
    public static let maxPayloadBytes = 256 * 1024
    /// Long strings (prompts, commands) are cut to this many characters when shrinking.
    public static let maxStringLength = 4096

    public static func run(input: Data, config: BridgeConfig, transport: Transport) -> HookOutput {
        // Bad input never reaches the app.
        guard let event = try? HookEvent.parse(input),
              let payload = preparePayload(input).flatMap({ tag($0, agent: config.agent) }) else { return .passThrough }
        let outcome = transport(payload, config.socketPath, config.timeout(for: event.kind))
        return HookOutput.from(outcome, eventKind: event.kind)
    }

    /// Claude's payloads pass unchanged; others get `"overnight_agent"` added.
    static func tag(_ payload: String, agent: AgentKind) -> String? {
        guard agent != .claude else { return payload }
        guard var object = (try? JSONSerialization.jsonObject(with: Data(payload.utf8))) as? [String: Any] else { return nil }
        object[AgentKind.payloadKey] = agent.rawValue
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Small payloads go through byte-for-byte. Large ones lose bulky fields
    /// (tool output, file contents) but keep what Overnight needs. nil = still too big.
    static func preparePayload(_ input: Data) -> String? {
        if input.count <= maxPayloadBytes { return String(data: input, encoding: .utf8) }

        guard var object = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any] else { return nil }
        object["tool_response"] = nil
        if let toolInput = object["tool_input"] as? [String: Any] {
            object["tool_input"] = toolInput.filter { ["command", "file_path"].contains($0.key) }
                .mapValues(truncated)
        }
        object = object.mapValues(truncated)
        object["overnight_truncated"] = true

        guard let data = try? JSONSerialization.data(withJSONObject: object),
              data.count <= maxPayloadBytes else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func truncated(_ value: Any) -> Any {
        guard let string = value as? String, string.count > maxStringLength else { return value }
        return String(string.prefix(maxStringLength))
    }
}
