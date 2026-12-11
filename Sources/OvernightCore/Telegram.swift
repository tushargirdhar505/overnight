import Foundation

// The small part of the Telegram Bot API that Overnight uses, as pure functions:
// reading updates and building request bodies. Networking lives in OvernightSystem.

public struct TelegramMessage: Equatable, Sendable {
    public let messageID: Int64
    public let chatID: Int64
    /// "private", "group", "supergroup" or "channel".
    public let chatType: String
    public let fromID: Int64?
    public let fromBot: Bool
    public let text: String?

    public init(messageID: Int64, chatID: Int64, chatType: String, fromID: Int64?, fromBot: Bool, text: String?) {
        self.messageID = messageID
        self.chatID = chatID
        self.chatType = chatType
        self.fromID = fromID
        self.fromBot = fromBot
        self.text = text
    }
}

/// A tap on an inline button.
public struct TelegramCallback: Equatable, Sendable {
    public let id: String
    public let fromID: Int64
    /// The chat of the message the button belongs to.
    public let chatID: Int64?
    public let messageID: Int64?
    public let data: String?

    public init(id: String, fromID: Int64, chatID: Int64?, messageID: Int64?, data: String?) {
        self.id = id
        self.fromID = fromID
        self.chatID = chatID
        self.messageID = messageID
        self.data = data
    }
}

public struct TelegramUpdate: Equatable, Sendable {
    public enum Content: Equatable, Sendable {
        case message(TelegramMessage)
        case callback(TelegramCallback)
        /// Anything else (edits, joins, …). Kept so the offset still moves past it.
        case other
    }

    public let updateID: Int64
    public let content: Content

    public init(updateID: Int64, content: Content) {
        self.updateID = updateID
        self.content = content
    }
}

public struct TelegramButton: Equatable, Sendable {
    public let text: String
    /// Up to 64 bytes, sent back to us when tapped.
    public let data: String

    public init(text: String, data: String) {
        self.text = text
        self.data = data
    }
}

public enum TelegramError: Error, Equatable {
    case api(code: Int, description: String, retryAfter: Int?)
    case malformed
    /// Couldn't reach Telegram. Deliberately carries no details: system network errors
    /// include the request URL, and the URL contains the bot token.
    case network
}

public enum TelegramAPI {
    public static let maxTextLength = 4096

    /// BotFather tokens look like `123456789:AAH…` (digits, a colon, then URL-safe characters).
    public static func isValidToken(_ token: String) -> Bool {
        token.wholeMatch(of: /[0-9]{5,12}:[A-Za-z0-9_\-]{30,50}/) != nil
    }

    public static func url(token: String, method: String) -> URL? {
        guard isValidToken(token), method.allSatisfy({ $0.isLetter }) else { return nil }
        return URL(string: "https://api.telegram.org/bot\(token)/\(method)")
    }

    // MARK: Reading

    public static func parseUpdates(_ data: Data) throws -> [TelegramUpdate] {
        guard let items = try result(data) as? [Any] else { throw TelegramError.malformed }
        return items.compactMap { item in
            guard let json = item as? [String: Any], let id = int64(json["update_id"]) else { return nil }
            if let m = json["message"] as? [String: Any], let message = message(m) {
                return TelegramUpdate(updateID: id, content: .message(message))
            }
            if let c = json["callback_query"] as? [String: Any], let callback = callback(c) {
                return TelegramUpdate(updateID: id, content: .callback(callback))
            }
            return TelegramUpdate(updateID: id, content: .other)
        }
    }

    public static func parseUsername(_ data: Data) throws -> String {
        guard let bot = try result(data) as? [String: Any],
              let name = bot["username"] as? String else { throw TelegramError.malformed }
        return name
    }

    public static func parseSentMessageID(_ data: Data) throws -> Int64 {
        guard let message = try result(data) as? [String: Any],
              let id = int64(message["message_id"]) else { throw TelegramError.malformed }
        return id
    }

    /// Checks `ok` and returns `result`; turns Telegram's error replies into `TelegramError.api`.
    public static func result(_ data: Data) throws -> Any {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let ok = json["ok"] as? Bool else { throw TelegramError.malformed }
        guard ok else {
            let parameters = json["parameters"] as? [String: Any]
            throw TelegramError.api(code: (json["error_code"] as? Int) ?? 0,
                                    description: (json["description"] as? String) ?? "",
                                    retryAfter: parameters?["retry_after"] as? Int)
        }
        guard let result = json["result"] else { throw TelegramError.malformed }
        return result
    }

    /// One past the newest update, so Telegram forgets everything we've seen. Never moves back.
    public static func nextOffset(after updates: [TelegramUpdate], current: Int64?) -> Int64? {
        guard let newest = updates.map(\.updateID).max() else { return current }
        return max(newest + 1, current ?? Int64.min)
    }

    private static func message(_ json: [String: Any]) -> TelegramMessage? {
        guard let id = int64(json["message_id"]),
              let chat = json["chat"] as? [String: Any], let chatID = int64(chat["id"]),
              let type = chat["type"] as? String else { return nil }
        let from = json["from"] as? [String: Any]
        return TelegramMessage(messageID: id, chatID: chatID, chatType: type,
                               fromID: int64(from?["id"]), fromBot: (from?["is_bot"] as? Bool) ?? false,
                               text: json["text"] as? String)
    }

    private static func callback(_ json: [String: Any]) -> TelegramCallback? {
        guard let id = json["id"] as? String,
              let from = json["from"] as? [String: Any], let fromID = int64(from["id"]) else { return nil }
        let message = json["message"] as? [String: Any]
        let chat = message?["chat"] as? [String: Any]
        return TelegramCallback(id: id, fromID: fromID, chatID: int64(chat?["id"]),
                                messageID: int64(message?["message_id"]), data: json["data"] as? String)
    }

    private static func int64(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        return number.int64Value
    }

    // MARK: Request bodies

    /// Plain text: no `parse_mode`, so nothing in a command can format or hide part of the message.
    public static func sendMessage(chatID: Int64, text: String, buttons: [[TelegramButton]]?) -> Data {
        var body: [String: Any] = ["chat_id": chatID, "text": fit(text)]
        if let buttons { body["reply_markup"] = keyboard(buttons) }
        return encode(body)
    }

    /// Replaces the text and removes the buttons, so a decided request can't be tapped again.
    public static func editMessage(chatID: Int64, messageID: Int64, text: String) -> Data {
        encode(["chat_id": chatID, "message_id": messageID, "text": fit(text), "reply_markup": keyboard([])])
    }

    public static func answerCallback(id: String, text: String) -> Data {
        encode(["callback_query_id": id, "text": text])
    }

    public static func getUpdates(offset: Int64?, timeout: Int) -> Data {
        var body: [String: Any] = ["timeout": timeout, "allowed_updates": ["message", "callback_query"]]
        if let offset { body["offset"] = offset }
        return encode(body)
    }

    private static func keyboard(_ rows: [[TelegramButton]]) -> [String: Any] {
        ["inline_keyboard": rows.map { $0.map { ["text": $0.text, "callback_data": $0.data] } }]
    }

    private static func fit(_ text: String) -> String {
        text.count <= maxTextLength ? text : String(text.prefix(maxTextLength - 1)) + "…"
    }

    private static func encode(_ object: [String: Any]) -> Data {
        // Only strings, numbers, arrays and dictionaries go in, so this can't fail.
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }
}

// MARK: - Pairing

public enum PairingResult: Equatable, Sendable {
    case paired(chatID: Int64)
    case wrongCode(attemptsLeft: Int)
    case tooManyAttempts
    case expired
    /// Not a pairing attempt (group chat, bot, no code).
    case ignored
    /// No pairing in progress.
    case notWaiting
}

/// Links Overnight to one private Telegram chat. The Mac shows a one-time code; the person
/// sends it to the bot. Only that chat can approve anything afterwards.
public struct Pairing: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case unpaired
        case waiting(code: String, expiresAt: ContinuousClock.Instant, attemptsLeft: Int)
        case paired(chatID: Int64)
    }

    public static let codeLifetime: Duration = .seconds(600)
    public static let maxAttempts = 5
    /// No 0/O, 1/I/L: easy to read on one screen and type on another.
    public static let codeAlphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    public private(set) var state: State

    public init(state: State = .unpaired) {
        self.state = state
    }

    public var pairedChatID: Int64? {
        if case .paired(let id) = state { return id }
        return nil
    }

    @discardableResult
    public mutating func begin(at time: ContinuousClock.Instant, code: String = randomCode()) -> String {
        state = .waiting(code: code, expiresAt: time.advanced(by: Self.codeLifetime), attemptsLeft: Self.maxAttempts)
        return code
    }

    /// Stops a pairing in progress. A finished pairing stays.
    public mutating func cancel() {
        if case .waiting = state { state = .unpaired }
    }

    public mutating func unpair() {
        state = .unpaired
    }

    public mutating func receive(_ message: TelegramMessage, at time: ContinuousClock.Instant) -> PairingResult {
        guard case .waiting(let code, let expiresAt, let attemptsLeft) = state else { return .notWaiting }
        guard message.chatType == "private", let from = message.fromID, from == message.chatID,
              !message.fromBot, let typed = Self.typedCode(message.text) else { return .ignored }
        guard time < expiresAt else {
            state = .unpaired
            return .expired
        }
        if Self.constantTimeEqual(typed, code) {
            state = .paired(chatID: message.chatID)
            return .paired(chatID: message.chatID)
        }
        let left = attemptsLeft - 1
        guard left > 0 else {
            state = .unpaired
            return .tooManyAttempts
        }
        state = .waiting(code: code, expiresAt: expiresAt, attemptsLeft: left)
        return .wrongCode(attemptsLeft: left)
    }

    public static func randomCode() -> String {
        var generator = SystemRandomNumberGenerator()
        return String((0..<8).map { _ in codeAlphabet.randomElement(using: &generator)! })
    }

    /// "/start CODE", "/start@bot CODE" or just "CODE"; case, spaces and dashes don't matter.
    private static func typedCode(_ text: String?) -> String? {
        guard var words = text?.split(whereSeparator: \.isWhitespace).map(String.init), !words.isEmpty else { return nil }
        if words[0].lowercased().hasPrefix("/start") { words.removeFirst() }
        let code = words.joined().replacingOccurrences(of: "-", with: "").uppercased()
        return code.isEmpty ? nil : code
    }

    private static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
}

// MARK: - Commands from the paired phone

public enum PhoneCommand: Equatable, Sendable {
    case answer(token: String, ApprovalAnswer, callbackID: String, messageID: Int64?)
    /// A tap we can't read: answer it so the spinner stops, but decide nothing.
    case unreadableButton(callbackID: String)
    case status, pause, resume, help

    public static func buttonData(token: String, answer: ApprovalAnswer) -> String {
        (answer == .allow ? "a:" : "d:") + token
    }

    /// nil for anything not from the paired person in the paired chat.
    public static func parse(_ update: TelegramUpdate, pairedChatID: Int64) -> PhoneCommand? {
        switch update.content {
        case .callback(let tap):
            guard tap.fromID == pairedChatID, tap.chatID == pairedChatID else { return nil }
            guard let data = tap.data, data.count > 2 else { return .unreadableButton(callbackID: tap.id) }
            let token = String(data.dropFirst(2))
            switch data.prefix(2) {
            case "a:": return .answer(token: token, .allow, callbackID: tap.id, messageID: tap.messageID)
            case "d:": return .answer(token: token, .deny, callbackID: tap.id, messageID: tap.messageID)
            default: return .unreadableButton(callbackID: tap.id)
            }
        case .message(let message):
            guard message.chatID == pairedChatID, message.fromID == pairedChatID, !message.fromBot else { return nil }
            let word = message.text?.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
            let name = word.split(separator: "@").first.map { $0.lowercased() } ?? ""
            switch name {
            case "/status": return .status
            case "/pause": return .pause
            case "/resume": return .resume
            default: return .help
            }
        case .other:
            return nil
        }
    }
}
