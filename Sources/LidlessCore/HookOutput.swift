import Foundation

/// What the hook process prints and how it exits, in the format Claude Code expects.
public struct HookOutput: Equatable, Sendable {
    public let stdout: String
    public let exitCode: Int32

    /// Print nothing, exit 0: Claude Code carries on with its normal behaviour.
    public static let passThrough = HookOutput(stdout: "", exitCode: 0)

    /// Fail-safe mapping: anything other than a real answer from the app is a pass-through.
    /// Lidless never turns an error into "allow".
    public static func from(_ outcome: BridgeOutcome, eventKind: HookEventKind) -> HookOutput {
        guard case .response(let response) = outcome else { return .passThrough }
        return forDecision(response.decision, reason: response.reason, eventKind: eventKind)
    }

    public static func forDecision(_ decision: BridgeDecision, reason: String?,
                                   eventKind: HookEventKind) -> HookOutput {
        // Only PreToolUse can approve or block a tool call.
        guard eventKind == .preToolUse, decision != .none else { return .passThrough }

        var inner: [String: Any] = [
            "hookEventName": "PreToolUse",
            "permissionDecision": decision.rawValue,
        ]
        if let reason { inner["permissionDecisionReason"] = reason }

        let object: [String: Any] = ["hookSpecificOutput": inner]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return .passThrough }
        return HookOutput(stdout: text, exitCode: 0)
    }
}
