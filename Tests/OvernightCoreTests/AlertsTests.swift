import Foundation
import Testing
@testable import OvernightCore

@Suite("Alerts")
struct AlertsTests {
    @Test("Durations read naturally", arguments: [
        (Duration.seconds(45), "45 s"), (.seconds(60), "1 min"), (.seconds(179), "2 min"),
        (.seconds(3600), "1 h"), (.seconds(7800), "2 h 10 min"), (.zero, "0 s"),
    ])
    func durations(d: Duration, text: String) {
        #expect(Alerts.duration(d) == text)
    }

    @Test("Telegram text is the title, a blank line, then the body")
    func telegramText() {
        #expect(Alert(title: "T", body: "B").telegramText == "T\n\nB")
        #expect(Alert(title: "T", body: "").telegramText == "T")
    }

    @Test("Finished keeps the existing wording")
    func finished() {
        let alert = Alerts.finished(folder: "app", lastMessage: "Done, API_KEY=zzz set.")
        #expect(alert.title == "✅ app finished")
        #expect(alert.body == "Done, API_KEY=••• set.")
        #expect(PhoneText.finished(folder: "app", lastMessage: "x") == "✅ app finished\n\nx")
    }

    @Test("Stalls name the folder, the wait and the last command (secrets hidden)")
    func stalled() {
        let alert = Alerts.stuck(.stalled(sessionID: "s", folder: "app", minutes: 15, lastCommand: "TOKEN=abc npm test"))
        #expect(alert.title == "⚠️ app: no progress for 15 min")
        #expect(alert.body == "Last command: TOKEN=••• npm test\nOvernight keeps the Mac awake; check on it when you can.")
        #expect(alert.priority == .high)
        let bare = Alerts.stuck(.stalled(sessionID: "s", folder: nil, minutes: 15, lastCommand: nil))
        #expect(bare.title == "⚠️ Claude: no progress for 15 min")
        #expect(!bare.body.contains("Last command"))
    }

    @Test("Loops say what repeats")
    func looping() {
        let alert = Alerts.stuck(.looping(sessionID: "s", folder: "app", command: "npm test", times: 5))
        #expect(alert.title == "🔁 app seems stuck in a loop")
        #expect(alert.body == "It ran this 5 times in a row:\nnpm test")
    }

    @Test("Back online says how long and whether the lid was closed")
    func backOnline() {
        #expect(Alerts.backOnline(after: .seconds(180), lidClosed: true)
                == Alert(title: "📶 Back online", body: "Your Mac was offline for 3 min (lid closed).", priority: .low))
        #expect(Alerts.backOnline(after: .seconds(45), lidClosed: false).body == "Your Mac was offline for 45 s.")
    }

    @Test("The away report lists what happened and leaves out what didn't")
    func awayReport() {
        let report = AwayReport(
            awayFor: .seconds(7800),
            sessions: [
                .init(folder: "app", toolUses: 42, activeFor: .seconds(3900), finished: true),
                .init(folder: nil, toolUses: 1, activeFor: .seconds(30), finished: false),
            ],
            approvals: .init(allowed: 2, denied: 1, expired: 1), stuckWarnings: 1,
            sleeps: [.batteryLow, .tooHot], offline: .init(times: 2, total: .seconds(120)))
        let alert = Alerts.awayReport(report)
        #expect(alert.title == "🌅 While you were away (2 h 10 min)")
        #expect(alert.body == """
        • app: finished · 42 tools · active 1 h 5 min
        • Claude: still going · 1 tool · active 30 s
        Approvals: 2 allowed, 1 denied, 1 went to the Mac
        ⚠️ 1 stuck warning
        Mac allowed to sleep: battery low, too hot
        📶 Offline 2 times (2 min in total)
        """)

        let quiet = Alerts.awayReport(AwayReport(awayFor: .seconds(3600), sessions: [], approvals: .init(),
                                                 stuckWarnings: 0, sleeps: [.offline], offline: .init()))
        #expect(quiet.body == "Mac allowed to sleep: offline")
    }
}

@Suite("ntfy")
struct NtfyTests {
    @Test("Topics are long, random and valid")
    func topics() {
        let topics = (0..<20).map { _ in Ntfy.randomTopic() }
        #expect(Set(topics).count == 20)
        for t in topics {
            #expect(t.hasPrefix("overnight-"))
            #expect(t.count >= 30)
            #expect(Ntfy.isValidTopic(t))
        }
    }

    @Test("Topic names are checked", arguments: [
        ("overnight-abc123", true), ("a", true), ("", false), ("has space", false), ("slash/x", false),
        ("dots.no", false), (String(repeating: "a", count: 65), false),
    ])
    func topicCheck(topic: String, valid: Bool) {
        #expect(Ntfy.isValidTopic(topic) == valid)
    }

    @Test("Servers must be https (http only for this Mac), with no login or extras in the URL", arguments: [
        ("https://ntfy.sh", "https://ntfy.sh"), ("https://ntfy.example.com/", "https://ntfy.example.com"),
        ("http://localhost:8080", "http://localhost:8080"), ("http://127.0.0.1", "http://127.0.0.1"),
        ("http://ntfy.example.com", nil), ("https://user:pw@ntfy.sh", nil), ("https://ntfy.sh?x=1", nil),
        ("ftp://ntfy.sh", nil), ("ntfy.sh", nil), ("", nil),
    ])
    func servers(input: String, expected: String?) {
        #expect(Ntfy.server(input)?.absoluteString == expected)
    }

    @Test("Messages are published as JSON to the server, with title, priority and tags")
    func publish() throws {
        let alert = Alert(title: "⚠️ app stuck", body: "Last command: npm test", priority: .high)
        let request = try #require(Ntfy.publish(server: URL(string: "https://ntfy.sh")!, topic: "overnight-x", alert: alert))
        #expect(request.url.absoluteString == "https://ntfy.sh")
        let json = try #require(try JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        #expect(json["topic"] as? String == "overnight-x")
        #expect(json["title"] as? String == "⚠️ app stuck")
        #expect(json["message"] as? String == "Last command: npm test")
        #expect(json["priority"] as? Int == 4)
        #expect(Ntfy.publish(server: URL(string: "https://ntfy.sh")!, topic: "bad topic", alert: alert) == nil)
    }

    @Test("Priorities map to ntfy's 1–5 scale")
    func priorities() {
        #expect(Ntfy.priority(.low) == 2)
        #expect(Ntfy.priority(.normal) == 3)
        #expect(Ntfy.priority(.high) == 4)
    }

    @Test("ntfy needs a message: an empty body falls back to the title")
    func emptyBody() throws {
        let request = try #require(Ntfy.publish(server: URL(string: "https://ntfy.sh")!, topic: "t",
                                                alert: Alert(title: "📶 Back online", body: "")))
        let json = try #require(try JSONSerialization.jsonObject(with: request.body) as? [String: Any])
        #expect(json["message"] as? String == "📶 Back online")
    }

    @Test("The subscribe link opens the topic on the server")
    func subscribeLink() {
        #expect(Ntfy.subscribeURL(server: URL(string: "https://ntfy.sh")!, topic: "overnight-x")?.absoluteString
                == "https://ntfy.sh/overnight-x")
    }
}
