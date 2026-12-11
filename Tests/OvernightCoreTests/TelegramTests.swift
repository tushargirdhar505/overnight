import Foundation
import Testing
@testable import OvernightCore

/// JSON shapes follow the Telegram Bot API (getUpdates, sendMessage, callback queries).
@Suite("Telegram API")
struct TelegramAPITests {
    private func updates(_ json: String) throws -> [TelegramUpdate] {
        try TelegramAPI.parseUpdates(Data(json.utf8))
    }

    @Test("Text messages are read with chat, sender and text")
    func message() throws {
        let u = try updates("""
        {"ok":true,"result":[{"update_id":100,"message":{"message_id":7,
          "from":{"id":42,"is_bot":false,"first_name":"T"},
          "chat":{"id":42,"type":"private"},"date":1,"text":"/status"}}]}
        """)
        #expect(u == [TelegramUpdate(updateID: 100, content: .message(TelegramMessage(
            messageID: 7, chatID: 42, chatType: "private", fromID: 42, fromBot: false, text: "/status")))])
    }

    @Test("Button taps are read as callback queries")
    func callback() throws {
        let u = try updates("""
        {"ok":true,"result":[{"update_id":101,"callback_query":{"id":"cb1",
          "from":{"id":42,"is_bot":false,"first_name":"T"},"chat_instance":"x","data":"a:tok",
          "message":{"message_id":9,"chat":{"id":42,"type":"private"},"date":1,"text":"…"}}}]}
        """)
        #expect(u == [TelegramUpdate(updateID: 101, content: .callback(TelegramCallback(
            id: "cb1", fromID: 42, chatID: 42, messageID: 9, data: "a:tok")))])
    }

    @Test("Other kinds of updates are kept as 'other' so the offset still moves on")
    func otherUpdates() throws {
        let u = try updates(#"{"ok":true,"result":[{"update_id":5,"edited_message":{"message_id":1}},{"update_id":6,"message":"weird"}]}"#)
        #expect(u.map(\.content) == [.other, .other])
        #expect(TelegramAPI.nextOffset(after: u, current: nil) == 7)
    }

    @Test("The next offset is one past the newest update, and never goes back")
    func offsets() throws {
        let u = try updates(#"{"ok":true,"result":[{"update_id":10},{"update_id":12},{"update_id":11}]}"#)
        #expect(TelegramAPI.nextOffset(after: u, current: 3) == 13)
        #expect(TelegramAPI.nextOffset(after: [], current: 3) == 3)
        #expect(TelegramAPI.nextOffset(after: [], current: nil) == nil)
        #expect(TelegramAPI.nextOffset(after: u, current: 50) == 50)
    }

    @Test("API errors are reported with Telegram's description and retry delay")
    func apiError() {
        #expect(throws: TelegramError.api(code: 401, description: "Unauthorized", retryAfter: nil)) {
            try updates(#"{"ok":false,"error_code":401,"description":"Unauthorized"}"#)
        }
        #expect(throws: TelegramError.api(code: 429, description: "Too Many Requests", retryAfter: 7)) {
            try updates(#"{"ok":false,"error_code":429,"description":"Too Many Requests","parameters":{"retry_after":7}}"#)
        }
        #expect(throws: TelegramError.malformed) { try updates("<html>") }
        #expect(throws: TelegramError.malformed) { try updates(#"{"ok":true,"result":{}}"#) }
    }

    @Test("A sent message's id is read from the reply")
    func sentMessageID() throws {
        #expect(try TelegramAPI.parseSentMessageID(Data(#"{"ok":true,"result":{"message_id":55,"chat":{"id":1}}}"#.utf8)) == 55)
        #expect(throws: TelegramError.malformed) {
            try TelegramAPI.parseSentMessageID(Data(#"{"ok":true,"result":true}"#.utf8))
        }
    }

    @Test("Method URLs use the bot token, and refuse tokens that could change the URL")
    func methodURL() {
        let token = "123456789:AAH-abcdefghijklmnopqrstuvwxyz012345"
        #expect(TelegramAPI.url(token: token, method: "getMe")?.absoluteString
                == "https://api.telegram.org/bot\(token)/getMe")
        #expect(TelegramAPI.url(token: "123:abc/../x", method: "getMe") == nil)
        #expect(TelegramAPI.url(token: "", method: "getMe") == nil)
    }

    @Test("Bot tokens are checked for the BotFather format", arguments: [
        ("123456789:AAH-abcdefghijklmnopqrstuvwxyz012345", true),
        ("  123456789:AAH-abcdefghijklmnopqrstuvwxyz012345\n", false),
        ("123456789", false),
        ("abc:AAH-abcdefghijklmnopqrstuvwxyz012345", false),
        ("123456789:short", false),
        ("123456789:AAH abcdefghijklmnopqrstuvwxyz012345", false),
    ])
    func tokenFormat(token: String, valid: Bool) {
        #expect(TelegramAPI.isValidToken(token) == valid)
    }

    // MARK: - Request bodies

    private func object(_ data: Data) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("sendMessage is plain text (no Markdown), with optional buttons")
    func sendMessageBody() throws {
        let body = try object(TelegramAPI.sendMessage(chatID: 42, text: "*hi* <b>", buttons: [
            [TelegramButton(text: "✅ Allow", data: "a:t"), TelegramButton(text: "❌ Deny", data: "d:t")],
        ]))
        #expect(body["chat_id"] as? Int == 42)
        #expect(body["text"] as? String == "*hi* <b>")
        #expect(body["parse_mode"] == nil)
        let markup = try #require(body["reply_markup"] as? [String: Any])
        let rows = try #require(markup["inline_keyboard"] as? [[[String: String]]])
        #expect(rows == [[["text": "✅ Allow", "callback_data": "a:t"], ["text": "❌ Deny", "callback_data": "d:t"]]])

        let plain = try object(TelegramAPI.sendMessage(chatID: 42, text: "x", buttons: nil))
        #expect(plain["reply_markup"] == nil)
    }

    @Test("Long text is cut to Telegram's 4096-character limit")
    func longText() throws {
        let body = try object(TelegramAPI.sendMessage(chatID: 1, text: String(repeating: "x", count: 5000), buttons: nil))
        let text = try #require(body["text"] as? String)
        #expect(text.count == 4096)
        #expect(text.hasSuffix("…"))
    }

    @Test("Editing a message replaces its text and removes its buttons")
    func editBody() throws {
        let body = try object(TelegramAPI.editMessage(chatID: 42, messageID: 9, text: "Allowed"))
        #expect(body["chat_id"] as? Int == 42)
        #expect(body["message_id"] as? Int == 9)
        #expect(body["text"] as? String == "Allowed")
        let markup = try #require(body["reply_markup"] as? [String: Any])
        #expect((markup["inline_keyboard"] as? [Any])?.isEmpty == true)
    }

    @Test("Answering a tap stops the button's spinner")
    func answerCallbackBody() throws {
        let body = try object(TelegramAPI.answerCallback(id: "cb1", text: "Allowed"))
        #expect(body["callback_query_id"] as? String == "cb1")
        #expect(body["text"] as? String == "Allowed")
    }

    @Test("getUpdates long-polls for messages and taps only")
    func getUpdatesBody() throws {
        let body = try object(TelegramAPI.getUpdates(offset: 13, timeout: 50))
        #expect(body["offset"] as? Int == 13)
        #expect(body["timeout"] as? Int == 50)
        #expect(body["allowed_updates"] as? [String] == ["message", "callback_query"])
        #expect(try object(TelegramAPI.getUpdates(offset: nil, timeout: 50))["offset"] == nil)
    }
}

@Suite("Phone pairing")
struct PairingTests {
    private let t0 = ContinuousClock.now
    private func at(_ s: Int) -> ContinuousClock.Instant { t0.advanced(by: .seconds(s)) }

    private func msg(_ text: String?, chat: Int64 = 42, type: String = "private",
                     from: Int64? = 42, bot: Bool = false) -> TelegramMessage {
        TelegramMessage(messageID: 1, chatID: chat, chatType: type, fromID: from, fromBot: bot, text: text)
    }

    private func waiting() -> Pairing {
        var p = Pairing()
        _ = p.begin(at: at(0), code: "K7M2P9QX")
        return p
    }

    @Test("Sending the code, with or without /start, pairs that chat", arguments: [
        "K7M2P9QX", "/start K7M2P9QX", "k7m2-p9qx", " K7M2 P9QX ", "/start@overnight_bot K7M2P9QX",
    ])
    func pairs(text: String) {
        var p = waiting()
        #expect(p.receive(msg(text), at: at(5)) == .paired(chatID: 42))
        #expect(p.state == .paired(chatID: 42))
    }

    @Test("Before pairing starts, nothing pairs")
    func notWaiting() {
        var p = Pairing()
        #expect(p.receive(msg("K7M2P9QX"), at: at(0)) == .notWaiting)
        #expect(p.state == .unpaired)
    }

    @Test("Wrong codes count down, and too many cancel pairing")
    func wrongCodes() {
        var p = waiting()
        for left in stride(from: Pairing.maxAttempts - 1, through: 1, by: -1) {
            #expect(p.receive(msg("WRONGCOD"), at: at(1)) == .wrongCode(attemptsLeft: left))
        }
        #expect(p.receive(msg("WRONGCOD"), at: at(1)) == .tooManyAttempts)
        #expect(p.state == .unpaired)
        #expect(p.receive(msg("K7M2P9QX"), at: at(2)) == .notWaiting)
    }

    @Test("The code stops working after its lifetime")
    func expiry() {
        var p = waiting()
        #expect(p.receive(msg("K7M2P9QX"), at: at(Int(Pairing.codeLifetime.components.seconds))) == .expired)
        #expect(p.state == .unpaired)
    }

    @Test("Groups, channels, bots and empty messages are ignored without using up attempts")
    func ignored() {
        var p = waiting()
        #expect(p.receive(msg("K7M2P9QX", type: "group"), at: at(1)) == .ignored)
        #expect(p.receive(msg("K7M2P9QX", from: nil), at: at(1)) == .ignored)
        #expect(p.receive(msg("K7M2P9QX", bot: true), at: at(1)) == .ignored)
        #expect(p.receive(msg(nil), at: at(1)) == .ignored)
        #expect(p.receive(msg("/start"), at: at(1)) == .ignored)
        #expect(p.receive(msg("K7M2P9QX"), at: at(2)) == .paired(chatID: 42))
    }

    @Test("Once paired, other chats can't take over")
    func pairedStays() {
        var p = waiting()
        _ = p.receive(msg("K7M2P9QX"), at: at(1))
        #expect(p.receive(msg("K7M2P9QX", chat: 99, from: 99), at: at(2)) == .notWaiting)
        #expect(p.state == .paired(chatID: 42))
    }

    @Test("Unpairing forgets the chat; cancelling only stops a pairing in progress")
    func unpairAndCancel() {
        var p = waiting()
        p.cancel()
        #expect(p.state == .unpaired)
        p = Pairing(state: .paired(chatID: 42))
        p.cancel()
        #expect(p.state == .paired(chatID: 42))
        p.unpair()
        #expect(p.state == .unpaired)
    }

    @Test("Real codes are 8 characters that are hard to mix up")
    func realCodes() {
        let codes = (0..<50).map { _ in Pairing.randomCode() }
        #expect(Set(codes).count == 50)
        for c in codes {
            #expect(c.count == 8)
            #expect(c.allSatisfy { Pairing.codeAlphabet.contains($0) })
        }
        #expect(!Pairing.codeAlphabet.contains("O"))
        #expect(!Pairing.codeAlphabet.contains("0"))
        #expect(!Pairing.codeAlphabet.contains("I"))
        #expect(!Pairing.codeAlphabet.contains("1"))
    }
}

@Suite("Phone commands")
struct PhoneCommandTests {
    private let me: Int64 = 42

    private func text(_ t: String, chat: Int64 = 42, from: Int64 = 42, bot: Bool = false) -> TelegramUpdate {
        TelegramUpdate(updateID: 1, content: .message(TelegramMessage(
            messageID: 3, chatID: chat, chatType: "private", fromID: from, fromBot: bot, text: t)))
    }

    private func tap(_ data: String?, chat: Int64? = 42, from: Int64 = 42) -> TelegramUpdate {
        TelegramUpdate(updateID: 1, content: .callback(TelegramCallback(
            id: "cb", fromID: from, chatID: chat, messageID: 9, data: data)))
    }

    @Test("Buttons carry the answer and the request's token")
    func buttonData() {
        #expect(PhoneCommand.buttonData(token: "tok", answer: .allow) == "a:tok")
        #expect(PhoneCommand.buttonData(token: "tok", answer: .deny) == "d:tok")
    }

    @Test("Taps from the paired chat answer a request")
    func taps() {
        #expect(PhoneCommand.parse(tap("a:tok"), pairedChatID: me)
                == .answer(token: "tok", .allow, callbackID: "cb", messageID: 9))
        #expect(PhoneCommand.parse(tap("d:tok"), pairedChatID: me)
                == .answer(token: "tok", .deny, callbackID: "cb", messageID: 9))
    }

    @Test("Taps with unreadable data are answered but decide nothing", arguments: ["x:tok", "a:", "allow", ""])
    func badTaps(data: String) {
        #expect(PhoneCommand.parse(tap(data), pairedChatID: me) == .unreadableButton(callbackID: "cb"))
    }

    @Test("Anything from another person or chat is ignored")
    func strangers() {
        #expect(PhoneCommand.parse(tap("a:tok", from: 99), pairedChatID: me) == nil)
        #expect(PhoneCommand.parse(tap("a:tok", chat: 99), pairedChatID: me) == nil)
        #expect(PhoneCommand.parse(tap("a:tok", chat: nil), pairedChatID: me) == nil)
        #expect(PhoneCommand.parse(text("/pause", chat: 99, from: 99), pairedChatID: me) == nil)
        #expect(PhoneCommand.parse(text("/pause", from: 99), pairedChatID: me) == nil)
        #expect(PhoneCommand.parse(text("/pause", bot: true), pairedChatID: me) == nil)
        #expect(PhoneCommand.parse(TelegramUpdate(updateID: 1, content: .other), pairedChatID: me) == nil)
    }

    @Test("Slash commands, with or without the bot's name", arguments: [
        ("/status", PhoneCommand.status), ("/status@overnight_bot", .status), ("/pause", .pause),
        ("/resume", .resume), ("/help", .help), ("/start", .help), ("/STATUS", .status),
        ("hello", .help), ("/rm -rf", .help),
    ])
    func commands(input: String, expected: PhoneCommand) {
        #expect(PhoneCommand.parse(text(input), pairedChatID: me) == expected)
    }
}
