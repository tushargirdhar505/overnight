import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

/// A Telegram bot in memory: records what Overnight sends; tests feed it updates.
final class FakeBot: PhoneBot, @unchecked Sendable {
    struct Sent: Equatable {
        let chatID: Int64
        let text: String
        let buttons: [[TelegramButton]]?
    }
    private let lock = NSLock()
    private var _sent: [Sent] = []
    private var _edits: [(Int64, String)] = []
    private var _answers: [(String, String)] = []
    private var _failSends = false
    private var _offsets: [Int64?] = []
    private var queued: [TelegramUpdate] = []
    /// Runs inside `send`, before it returns (to simulate a tap racing the reply).
    var duringSend: (@Sendable (Int64) async -> Void)?

    var sent: [Sent] { lock.withLock { _sent } }
    var edits: [(messageID: Int64, text: String)] { lock.withLock { _edits.map { ($0.0, $0.1) } } }
    var answers: [(id: String, text: String)] { lock.withLock { _answers.map { ($0.0, $0.1) } } }
    var offsets: [Int64?] { lock.withLock { _offsets } }
    func failSends(_ fail: Bool) { lock.withLock { _failSends = fail } }
    func queue(_ updates: [TelegramUpdate]) { lock.withLock { queued += updates } }

    func updates(offset: Int64?, wait: Int) async throws -> [TelegramUpdate] {
        lock.withLock {
            _offsets.append(offset)
            defer { queued = [] }
            return queued
        }
    }

    func send(chatID: Int64, text: String, buttons: [[TelegramButton]]?) async throws -> Int64 {
        let (fail, id): (Bool, Int64) = lock.withLock {
            _sent.append(Sent(chatID: chatID, text: text, buttons: buttons))
            return (_failSends, Int64(1000 + _sent.count))
        }
        if fail { throw TelegramError.network }
        await duringSend?(id)
        return id
    }

    func edit(chatID: Int64, messageID: Int64, text: String) async throws {
        lock.withLock { _edits.append((messageID, text)) }
    }

    func answerCallback(id: String, text: String) async throws {
        lock.withLock { _answers.append((id, text)) }
    }
}

@Suite("Phone link")
struct PhoneLinkTests {
    static let me: Int64 = 42

    final class Rig: @unchecked Sendable {
        let bot = FakeBot()
        let world = FakeWorld()
        let paused = Locked<[Bool]>([])
        let pairings = Locked<[Int64?]>([])
        let link: PhoneLink

        init(paired: Bool = true) {
            let world = self.world, paused = self.paused, pairings = self.pairings
            link = PhoneLink(bot: bot, chatID: paired ? PhoneLinkTests.me : nil,
                             now: { world.now },
                             statusText: { "☀️ Keeping your Mac awake" },
                             setPaused: { value in paused.update { $0.append(value) } },
                             onPairingChange: { id in pairings.update { $0.append(id) } })
        }

        func permission(_ session: String = "s1", command: String = "npm install") throws -> HookEvent {
            try HookEvent.parse(Data("""
            {"session_id":"\(session)","hook_event_name":"PermissionRequest","cwd":"/Users/me/app",
             "tool_name":"Bash","tool_input":{"command":"\(command)"}}
            """.utf8))
        }

        /// Starts an approval and waits until its message has gone out.
        func startApproval(_ session: String = "s1", id: String = "req") async throws -> Task<BridgeDecision, Never> {
            let event = try permission(session)
            let before = bot.sent.count
            let task = Task { await link.approve(event, requestID: id) }
            for _ in 0..<200 where bot.sent.count == before { try await Task.sleep(for: .milliseconds(5)) }
            try #require(bot.sent.count == before + 1)
            return task
        }

        /// The token in the newest message's Allow button.
        var lastToken: String {
            String(bot.sent.last?.buttons?.first?.first?.data.dropFirst(2) ?? "")
        }

        func tap(_ answer: ApprovalAnswer, token: String? = nil, from: Int64 = PhoneLinkTests.me,
                 messageID: Int64 = 1001, callbackID: String = "cb") async {
            let data = PhoneCommand.buttonData(token: token ?? lastToken, answer: answer)
            await link.process([TelegramUpdate(updateID: 1, content: .callback(TelegramCallback(
                id: callbackID, fromID: from, chatID: from, messageID: messageID, data: data)))])
        }

        func say(_ text: String, from: Int64 = PhoneLinkTests.me, update: Int64 = 1) async {
            await link.process([TelegramUpdate(updateID: update, content: .message(TelegramMessage(
                messageID: 5, chatID: from, chatType: "private", fromID: from, fromBot: false, text: text)))])
        }
    }

    // MARK: - Approvals

    @Test("An approval goes to the paired chat with Allow and Deny, and a tap answers it",
          arguments: [(ApprovalAnswer.allow, BridgeDecision.allow, "Allowed"), (.deny, .deny, "Denied")])
    func approval(answer: ApprovalAnswer, decision: BridgeDecision, toast: String) async throws {
        let rig = Rig()
        let task = try await rig.startApproval()
        let message = try #require(rig.bot.sent.last)
        #expect(message.chatID == Self.me)
        #expect(message.text.contains("npm install"))
        #expect(message.buttons?.first?.map(\.text) == ["✅ Allow", "❌ Deny"])

        await rig.tap(answer)
        #expect(await task.value(within: .seconds(5)) == decision)
        #expect(rig.bot.answers.map(\.text) == [toast])
        #expect(rig.bot.edits.first?.messageID == 1001)
        #expect(rig.bot.edits.first?.text.hasPrefix(answer == .allow ? "✅ Allowed" : "❌ Denied") == true)
        #expect(await rig.link.pendingCount == 0)
    }

    @Test("A second tap changes nothing")
    func doubleTap() async throws {
        let rig = Rig()
        let task = try await rig.startApproval()
        let token = rig.lastToken
        await rig.tap(.deny, token: token)
        await rig.tap(.allow, token: token, callbackID: "cb2")
        #expect(await task.value(within: .seconds(5)) == .deny)
        #expect(rig.bot.answers.map(\.text) == ["Denied", "Already denied"])
        #expect(rig.bot.edits.count == 1)
    }

    @Test("Taps from anyone else are ignored")
    func strangerTap() async throws {
        let rig = Rig()
        let task = try await rig.startApproval()
        await rig.tap(.allow, from: 99)
        #expect(await rig.link.pendingCount == 1)
        #expect(rig.bot.answers.isEmpty)
        await rig.tap(.deny)
        #expect(await task.value(within: .seconds(5)) == .deny)
    }

    @Test("A tap that arrives before Telegram confirms the message still counts")
    func tapDuringSend() async throws {
        let rig = Rig()
        let link = rig.link, bot = rig.bot
        bot.duringSend = { messageID in
            let token = String(bot.sent.last?.buttons?.first?.first?.data.dropFirst(2) ?? "")
            await link.process([TelegramUpdate(updateID: 1, content: .callback(TelegramCallback(
                id: "cb", fromID: PhoneLinkTests.me, chatID: PhoneLinkTests.me, messageID: messageID,
                data: PhoneCommand.buttonData(token: token, answer: .allow))))])
        }
        let event = try rig.permission()
        #expect(await within { await link.approve(event, requestID: "r") } == .allow)
    }

    @Test("If the message can't be sent, the Mac's dialog takes over at once")
    func sendFails() async throws {
        let rig = Rig()
        rig.bot.failSends(true)
        let event = try rig.permission()
        #expect(await within { await rig.link.approve(event, requestID: "r") } == BridgeDecision.none)
        #expect(await rig.link.pendingCount == 0)
    }

    @Test("Without a paired phone nothing is sent")
    func notPaired() async throws {
        let rig = Rig(paired: false)
        let event = try rig.permission()
        #expect(await within { await rig.link.approve(event, requestID: "r") } == BridgeDecision.none)
        #expect(rig.bot.sent.isEmpty)
    }

    @Test("After the phone timeout the request goes to the Mac and the message says so")
    func expiry() async throws {
        let rig = Rig()
        let task = try await rig.startApproval()
        rig.world.advance(ApprovalDesk.phoneTimeout - .seconds(1))
        await rig.link.tick()
        #expect(await rig.link.pendingCount == 1)
        rig.world.advance(.seconds(1))
        await rig.link.tick()
        #expect(await task.value(within: .seconds(5)) == BridgeDecision.none)
        #expect(rig.bot.edits.first?.text.hasPrefix("⌛ Sent to the Mac") == true)
        await rig.tap(.allow)
        #expect(rig.bot.answers.last?.text == "Too late: it went to the Mac")
    }

    @Test("When a session ends, its waiting approvals are dropped")
    func sessionEnds() async throws {
        let rig = Rig()
        let a = try await rig.startApproval("a", id: "1")
        let b = try await rig.startApproval("b", id: "2")
        await rig.link.sessionEnded("a")
        #expect(await a.value(within: .seconds(5)) == BridgeDecision.none)
        #expect(await rig.link.pendingCount == 1)
        await rig.tap(.allow)
        #expect(await b.value(within: .seconds(5)) == .allow)
    }

    @Test("Shutting down hands every waiting approval back to the Mac")
    func shutdown() async throws {
        let rig = Rig()
        let a = try await rig.startApproval("a", id: "1")
        await rig.link.shutdown()
        #expect(await a.value(within: .seconds(5)) == BridgeDecision.none)
        #expect(rig.bot.edits.first?.text.hasPrefix("⌛ Sent to the Mac") == true)
    }

    // MARK: - Pairing

    @Test("Pairing: the right code links the chat, says hello and is saved")
    func pairing() async throws {
        let rig = Rig(paired: false)
        let code = try #require(await rig.link.beginPairing())
        #expect(await rig.link.pairingCode == code)
        await rig.say("/start \(code)")
        #expect(await rig.link.pairedChatID == Self.me)
        #expect(await rig.link.pairingCode == nil)
        #expect(rig.pairings.get() == [Self.me])
        #expect(rig.bot.sent.last?.chatID == Self.me)
        #expect(rig.bot.sent.last?.text.hasPrefix("✅ Connected") == true)
    }

    @Test("A wrong code gets a reply with the tries left")
    func wrongCode() async throws {
        let rig = Rig(paired: false)
        _ = await rig.link.beginPairing()
        await rig.say("NOPENOPE")
        #expect(await rig.link.pairedChatID == nil)
        #expect(rig.bot.sent.last?.text.contains("\(Pairing.maxAttempts - 1)") == true)
    }

    @Test("Unpairing forgets the chat and tells the phone")
    func unpair() async throws {
        let rig = Rig()
        await rig.link.unpair()
        #expect(await rig.link.pairedChatID == nil)
        #expect(rig.pairings.get() == [nil])
        #expect(rig.bot.sent.last?.chatID == Self.me)
    }

    @Test("A new bot token needs pairing again")
    func newBot() async throws {
        let rig = Rig()
        await rig.link.setBot(FakeBot())
        #expect(await rig.link.pairedChatID == nil)
        #expect(rig.pairings.get() == [nil])
    }

    // MARK: - Commands and notifications

    @Test("/status replies with the Mac's status")
    func status() async {
        let rig = Rig()
        await rig.say("/status")
        #expect(rig.bot.sent.last?.text == "☀️ Keeping your Mac awake")
    }

    @Test("/pause and /resume switch Overnight and confirm")
    func pauseResume() async {
        let rig = Rig()
        await rig.say("/pause")
        await rig.say("/resume")
        #expect(rig.paused.get() == [true, false])
        #expect(rig.bot.sent.count == 2)
    }

    @Test("Anything else gets the help text; strangers get nothing")
    func help() async {
        let rig = Rig()
        await rig.say("hi")
        #expect(rig.bot.sent.last?.text == PhoneText.help)
        await rig.say("/pause", from: 99)
        #expect(rig.bot.sent.count == 1)
        #expect(rig.paused.get().isEmpty)
    }

    @Test("Notifications go to the paired chat, and are skipped when not paired")
    func notify() async {
        let rig = Rig()
        await rig.link.notify("✅ app finished")
        #expect(rig.bot.sent.last == FakeBot.Sent(chatID: Self.me, text: "✅ app finished", buttons: nil))
        let unpaired = Rig(paired: false)
        await unpaired.link.notify("x")
        #expect(unpaired.bot.sent.isEmpty)
    }

    // MARK: - Polling

    @Test("Polling passes the next offset, so updates are seen once")
    func polling() async throws {
        let rig = Rig()
        rig.bot.queue([TelegramUpdate(updateID: 10, content: .other)])
        try await rig.link.pollOnce(wait: 0)
        try await rig.link.pollOnce(wait: 0)
        #expect(rig.bot.offsets == [nil, 11])
    }
}
