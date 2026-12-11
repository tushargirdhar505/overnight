import Foundation

/// A message for the phone: Telegram shows "title, blank line, body"; ntfy has a real title.
public struct Alert: Equatable, Sendable {
    public enum Priority: Equatable, Sendable { case low, normal, high }

    public let title: String
    public let body: String
    public let priority: Priority

    public init(title: String, body: String, priority: Priority = .normal) {
        self.title = title
        self.body = body
        self.priority = priority
    }

    public var telegramText: String { body.isEmpty ? title : title + "\n\n" + body }
}

/// Every alert Overnight sends. Plain text, secrets hidden, kept short.
public enum Alerts {
    public static func finished(folder: String?, lastMessage: String?) -> Alert {
        let body = lastMessage.map { shorten(Redactor.redact($0.trimmingCharacters(in: .whitespacesAndNewlines)),
                                             to: PhoneText.maxMessageLength) } ?? ""
        return Alert(title: "✅ \(folder ?? "Claude") finished", body: body)
    }

    public static func stuck(_ alert: StuckAlert) -> Alert {
        switch alert {
        case .stalled(_, let folder, let minutes, let command):
            var lines: [String] = []
            if let command { lines.append("Last command: " + shorten(Redactor.redact(command), to: 300)) }
            lines.append("Overnight keeps the Mac awake; check on it when you can.")
            return Alert(title: "⚠️ \(folder ?? "Claude"): no progress for \(minutes) min",
                         body: lines.joined(separator: "\n"), priority: .high)
        case .looping(_, let folder, let command, let times):
            return Alert(title: "🔁 \(folder ?? "Claude") seems stuck in a loop",
                         body: "It ran this \(times) times in a row:\n" + shorten(Redactor.redact(command), to: 300),
                         priority: .high)
        }
    }

    public static func backOnline(after duration: Duration, lidClosed: Bool) -> Alert {
        Alert(title: "📶 Back online",
              body: "Your Mac was offline for \(Self.duration(duration))\(lidClosed ? " (lid closed)" : "").",
              priority: .low)
    }

    public static func awayReport(_ r: AwayReport) -> Alert {
        var lines = r.sessions.map { s in
            let tools = "\(s.toolUses) tool\(s.toolUses == 1 ? "" : "s")"
            return "• \(s.folder ?? "Claude"): \(s.finished ? "finished" : "still going") · \(tools) · active \(duration(s.activeFor))"
        }
        if r.approvals.total > 0 {
            var parts: [String] = []
            if r.approvals.allowed > 0 { parts.append("\(r.approvals.allowed) allowed") }
            if r.approvals.denied > 0 { parts.append("\(r.approvals.denied) denied") }
            if r.approvals.expired > 0 { parts.append("\(r.approvals.expired) went to the Mac") }
            lines.append("Approvals: " + parts.joined(separator: ", "))
        }
        if r.stuckWarnings > 0 {
            lines.append("⚠️ \(r.stuckWarnings) stuck warning\(r.stuckWarnings == 1 ? "" : "s")")
        }
        if !r.sleeps.isEmpty {
            lines.append("Mac allowed to sleep: " + r.sleeps.map(describe).joined(separator: ", "))
        }
        if r.offline.times > 0 {
            lines.append("📶 Offline \(r.offline.times) time\(r.offline.times == 1 ? "" : "s") (\(duration(r.offline.total)) in total)")
        }
        return Alert(title: "🌅 While you were away (\(duration(r.awayFor)))", body: lines.joined(separator: "\n"))
    }

    /// "45 s", "3 min", "2 h 10 min". Minutes round down.
    public static func duration(_ d: Duration) -> String {
        let seconds = max(0, Int(d.components.seconds))
        if seconds < 60 { return "\(seconds) s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return rest == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(rest) min"
    }

    static func describe(_ reason: SleepReason) -> String {
        switch reason {
        case .batteryLow: "battery low"
        case .tooHot: "too hot"
        case .idle: "no agents working"
        case .offline: "offline"
        case .lidClosedOnBattery: "lid closed on battery"
        case .paused: "paused"
        }
    }

    static func shorten(_ text: String, to limit: Int) -> String {
        text.count <= limit ? text : String(text.prefix(limit - 1)) + "…"
    }
}

/// ntfy (ntfy.sh or your own server): push alerts without Telegram. Anyone who knows the
/// topic can read it, so the topic is long and random. Alerts only: no approve buttons.
public enum Ntfy {
    public static let defaultServer = URL(string: "https://ntfy.sh")!

    public struct Request: Equatable, Sendable {
        public let url: URL
        public let body: Data
    }

    public static func randomTopic() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        var generator = SystemRandomNumberGenerator()
        return "overnight-" + String((0..<24).map { _ in alphabet.randomElement(using: &generator)! })
    }

    public static func isValidTopic(_ topic: String) -> Bool {
        topic.wholeMatch(of: /[A-Za-z0-9_\-]{1,64}/) != nil
    }

    /// https only, except http to this Mac itself. No login, query or fragment in the URL.
    public static func server(_ text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespaces)
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        guard let components = URLComponents(string: trimmed), let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else { return nil }
        let local = ["localhost", "127.0.0.1", "::1"].contains(host)
        guard components.scheme == "https" || (components.scheme == "http" && local) else { return nil }
        return components.url
    }

    /// JSON publishing (POST to the server root): titles with emoji work, unlike HTTP headers.
    public static func publish(server: URL, topic: String, alert: Alert) -> Request? {
        guard isValidTopic(topic) else { return nil }
        let body: [String: Any] = [
            "topic": topic, "title": alert.title,
            "message": alert.body.isEmpty ? alert.title : alert.body,
            "priority": priority(alert.priority),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return nil }
        return Request(url: server, body: data)
    }

    public static func priority(_ p: Alert.Priority) -> Int {
        switch p {
        case .low: 2
        case .normal: 3
        case .high: 4
        }
    }

    public static func subscribeURL(server: URL, topic: String) -> URL? {
        guard isValidTopic(topic) else { return nil }
        return server.appendingPathComponent(topic)
    }
}
