import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

/// Records alerts instead of sending them.
final class FakeAlerts: AlertSending, @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [Alert] = []
    var sent: [Alert] { lock.withLock { _sent } }
    var titles: [String] { sent.map(\.title) }
    func send(_ alert: Alert) async { lock.withLock { _sent.append(alert) } }
}

@Suite("Alert sending")
struct AlertSenderTests {
    @Test("ntfy alerts are posted as JSON to the server")
    func ntfy() async throws {
        let http = FakeHTTP()
        http.reply(#"{"id":"x","event":"message"}"#)
        let client = try #require(NtfyClient(server: Ntfy.defaultServer, topic: "overnight-test", http: http))
        try await client.publish(Alert(title: "📶 Back online", body: "3 min", priority: .low))
        #expect(http.calls.first?.url == Ntfy.defaultServer)
        let json = try http.body(0)
        #expect(json["topic"] as? String == "overnight-test")
        #expect(json["title"] as? String == "📶 Back online")
    }

    @Test("ntfy refuses a bad topic")
    func badTopic() {
        #expect(NtfyClient(server: Ntfy.defaultServer, topic: "bad topic", http: FakeHTTP()) == nil)
    }

    @Test("ntfy errors are reported by publish but never thrown by send")
    func ntfyErrors() async throws {
        let http = FakeHTTP()
        http.reply(#"{"code":40301,"http":403,"error":"forbidden"}"#)
        let client = try #require(NtfyClient(server: Ntfy.defaultServer, topic: "t", http: http))
        await #expect(throws: NtfyClient.Failure.rejected("forbidden")) {
            try await client.publish(Alert(title: "x", body: ""))
        }
        await client.send(Alert(title: "x", body: ""))  // must not throw or crash
    }

    @Test("The router sends every alert to every channel, and channels can change")
    func router() async {
        let a = FakeAlerts(), b = FakeAlerts()
        let router = AlertRouter(channels: [a])
        await router.send(Alert(title: "one", body: ""))
        router.setExtra(b)
        await router.send(Alert(title: "two", body: ""))
        router.setExtra(nil)
        await router.send(Alert(title: "three", body: ""))
        #expect(a.titles == ["one", "two", "three"])
        #expect(b.titles == ["two"])
    }

    @Test("PhoneLink sends alerts as Telegram text")
    func phoneLinkAlerts() async {
        let bot = FakeBot()
        let link = PhoneLink(bot: bot, chatID: 42, now: { .now }, statusText: { "" }, setPaused: { _ in },
                             onPairingChange: { _ in })
        await link.send(Alert(title: "T", body: "B"))
        #expect(bot.sent.map(\.text) == ["T\n\nB"])
    }
}

@Suite("ntfy setup")
struct NtfySetupTests {
    @Test("Turned off means no client")
    func off() {
        #expect(NtfySetup.client(enabled: false, server: "https://ntfy.sh", topic: "t") == .success(nil))
    }

    @Test("On, with a good server and topic, gives a client for that server and topic")
    func on() throws {
        let client = try #require(try NtfySetup.client(enabled: true, server: "https://ntfy.example.com/", topic: "overnight-x").get())
        #expect(client.server.absoluteString == "https://ntfy.example.com")
        #expect(client.topic == "overnight-x")
    }

    @Test("An empty server means ntfy.sh")
    func defaultServer() throws {
        let client = try #require(try NtfySetup.client(enabled: true, server: "  ", topic: "t").get())
        #expect(client.server == Ntfy.defaultServer)
    }

    @Test("Bad servers and topics are explained", arguments: [
        ("http://ntfy.example.com", "t", NtfySetup.Problem.badServer),
        ("https://ntfy.sh", "bad topic", .badTopic),
        ("https://ntfy.sh", "", .badTopic),
    ])
    func problems(server: String, topic: String, problem: NtfySetup.Problem) {
        #expect(NtfySetup.client(enabled: true, server: server, topic: topic) == .failure(problem))
        #expect(!problem.message.isEmpty)
    }
}
