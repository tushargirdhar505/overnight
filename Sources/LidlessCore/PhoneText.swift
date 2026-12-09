import Foundation

/// Hides things that look like secrets before text leaves the Mac. Telegram bot chats are
/// not end-to-end encrypted, so commands and messages pass through Telegram's servers.
///
/// Best effort: it catches common shapes, not every possible secret.
public enum Redactor {
    public static let mask = "•••"

    private struct Rule {
        let regex: NSRegularExpression
        let template: String
    }

    private static func rule(_ pattern: String, _ template: String = mask) -> Rule {
        // The patterns are constants, so a failure here is a programming error.
        Rule(regex: try! NSRegularExpression(pattern: pattern), template: template)
    }

    private static let rules: [Rule] = [
        // Whole private key blocks.
        rule(#"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#),
        // scheme://user:password@host
        rule(#"([A-Za-z][A-Za-z0-9+.\-]*://[^/\s:@]+:)[^@\s/]+@"#, "$1\(mask)@"),
        rule(#"(?i)(\bbearer\s+)[A-Za-z0-9._~+/=\-]+"#, "$1\(mask)"),
        // Well-known token formats.
        rule(#"\bsk-[A-Za-z0-9_\-]{20,}"#),
        rule(#"\bgh[pousr]_[A-Za-z0-9]{30,}"#),
        rule(#"\bgithub_pat_[A-Za-z0-9_]{20,}"#),
        rule(#"\bglpat-[A-Za-z0-9_\-]{20,}"#),
        rule(#"\bxox[abposr]-[A-Za-z0-9\-]{10,}"#),
        rule(#"\bAKIA[0-9A-Z]{16}\b"#),
        rule(#"\b[0-9]{8,12}:[A-Za-z0-9_\-]{30,}"#),
        rule(#"\beyJ[A-Za-z0-9_\-]{5,}\.eyJ[A-Za-z0-9_\-]{5,}\.[A-Za-z0-9_\-]{5,}"#),
        // NAME=value, NAME: value, "name": "value" for secret-sounding names.
        rule(#"(?i)([A-Za-z0-9_\-]*(?:api[_\-]?key|access[_\-]?key|token|secret|password|passwd|pwd)["']?\s*[:=]\s*)("[^"]*"|'[^']*'|[^\s"',}]+)"#,
             "$1\(mask)"),
    ]

    public static func redact(_ text: String) -> String {
        rules.reduce(text) { text, rule in
            rule.regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                                withTemplate: rule.template)
        }
    }
}

/// Every message Lidless sends to the phone. Plain text, secrets hidden, kept short.
public enum PhoneText {
    public static let maxDetailLength = 800
    public static let maxMessageLength = 500

    public static func approval(_ request: ApprovalRequest) -> String {
        let minutes = Int(((request.expiresAt - request.openedAt) / .seconds(60)).rounded())
        return paragraphs([
            "🔐 \(request.folder ?? "Claude") wants to use \(request.toolName)",
            detail(request.detail),
            "Answer within \(minutes) min, or it waits for you on the Mac.",
        ])
    }

    public static func approvalButtons(token: String) -> [[TelegramButton]] {
        [[TelegramButton(text: "✅ Allow", data: PhoneCommand.buttonData(token: token, answer: .allow)),
          TelegramButton(text: "❌ Deny", data: PhoneCommand.buttonData(token: token, answer: .deny))]]
    }

    public static func decided(_ request: ApprovalRequest, _ answer: ApprovalAnswer) -> String {
        let mark = answer == .allow ? "✅ Allowed" : "❌ Denied"
        return paragraphs(["\(mark) · \(request.folder ?? "Claude") · \(request.toolName)", detail(request.detail)])
    }

    public static func expired(_ request: ApprovalRequest) -> String {
        paragraphs(["⌛ Sent to the Mac · \(request.folder ?? "Claude") · \(request.toolName)", detail(request.detail)])
    }

    public static func finished(folder: String?, lastMessage: String?) -> String {
        let body = lastMessage.map { shorten(Redactor.redact($0.trimmingCharacters(in: .whitespacesAndNewlines)),
                                             to: maxMessageLength) } ?? ""
        return paragraphs(["✅ \(folder ?? "Claude") finished", body])
    }

    /// The small pop-up Telegram shows after a tap.
    public static func tapResult(_ result: AnswerResult) -> String {
        switch result {
        case .decided(_, .allow): "Allowed"
        case .decided(_, .deny): "Denied"
        case .alreadyDecided(.allow): "Already allowed"
        case .alreadyDecided(.deny): "Already denied"
        case .expired: "Too late: it went to the Mac"
        case .unknown: "This request is no longer open"
        }
    }

    public static let help = """
    Lidless keeps your Mac awake while Claude works, and asks you here when Claude needs permission.

    /status – what's running
    /pause – let the Mac sleep normally
    /resume – keep it awake for agents again
    """

    private static func detail(_ text: String) -> String {
        shorten(Redactor.redact(text), to: maxDetailLength)
    }

    private static func shorten(_ text: String, to limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 1)) + "…"
    }

    private static func paragraphs(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}
