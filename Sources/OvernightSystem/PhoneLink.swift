import Foundation
import OvernightCore

/// What PhoneLink needs from Telegram (TelegramBot in the app, a fake in tests).
public protocol PhoneBot: Sendable {
    func updates(offset: Int64?, wait: Int) async throws -> [TelegramUpdate]
    func send(chatID: Int64, text: String, buttons: [[TelegramButton]]?) async throws -> Int64
    func edit(chatID: Int64, messageID: Int64, text: String) async throws
    func answerCallback(id: String, text: String) async throws
}

extension TelegramBot: PhoneBot {}

/// Overnight's side of the conversation with your phone: sends approvals and waits for taps,
/// pairs a chat, answers /status, /pause and /resume, and sends notifications.
///
/// Fail-safe: anything that goes wrong (not paired, can't send, too slow, shutting down)
/// answers `.none`, and Claude Code shows its normal dialog on the Mac.
public actor PhoneLink {
    private var bot: PhoneBot?
    private var pairing: Pairing
    private var desk = ApprovalDesk()
    private var waiting: [String: CheckedContinuation<BridgeDecision, Never>] = [:]   // by token
    private var messageIDs: [String: Int64] = [:]                                     // by token
    private var offset: Int64?

    private let now: @Sendable () -> ContinuousClock.Instant
    private let statusText: @Sendable () async -> String
    private let setPaused: @Sendable (Bool) async -> Void
    private let onPairingChange: @Sendable (Int64?) -> Void

    public init(bot: PhoneBot?, chatID: Int64?,
                now: @escaping @Sendable () -> ContinuousClock.Instant,
                statusText: @escaping @Sendable () async -> String,
                setPaused: @escaping @Sendable (Bool) async -> Void,
                onPairingChange: @escaping @Sendable (Int64?) -> Void) {
        self.bot = bot
        self.pairing = Pairing(state: chatID.map { .paired(chatID: $0) } ?? .unpaired)
        self.now = now
        self.statusText = statusText
        self.setPaused = setPaused
        self.onPairingChange = onPairingChange
    }

    public var pairedChatID: Int64? { pairing.pairedChatID }
    public var hasBot: Bool { bot != nil }
    public var isReady: Bool { bot != nil && pairing.pairedChatID != nil }
    public var pendingCount: Int { desk.pending.count }

    public var pairingCode: String? {
        if case .waiting(let code, let expiresAt, _) = pairing.state, now() < expiresAt { return code }
        return nil
    }

    // MARK: - Setup

    /// A different bot can't reach the old chat until it's paired again.
    public func setBot(_ newBot: PhoneBot?) {
        bot = newBot
        offset = nil
        handBackAll()
        if pairing.state != .unpaired {
            pairing.unpair()
            onPairingChange(nil)
        }
    }

    /// Returns the code to send to the bot, or nil without a bot.
    public func beginPairing() -> String? {
        guard bot != nil else { return nil }
        return pairing.begin(at: now())
    }

    public func cancelPairing() { pairing.cancel() }

    public func unpair() async {
        let chat = pairing.pairedChatID
        handBackAll()
        pairing.unpair()
        onPairingChange(nil)
        if let chat { await say("Overnight is no longer connected to this chat.", to: chat) }
    }

    // MARK: - Approvals

    /// Sends the request to the phone and waits for a tap, the timeout, or the session ending.
    public func approve(_ event: HookEvent, requestID: String) async -> BridgeDecision {
        guard let bot, let chat = pairing.pairedChatID,
              let request = desk.open(event, requestID: requestID, at: now()) else { return .none }
        if waiting[request.token] != nil { return .none }  // the same request twice: one waiter only
        return await withCheckedContinuation { continuation in
            // Registered before sending, so even a tap that beats Telegram's reply finds it.
            waiting[request.token] = continuation
            Task { await self.deliver(request, bot: bot, chat: chat) }
        }
    }

    private func deliver(_ request: ApprovalRequest, bot: PhoneBot, chat: Int64) async {
        do {
            let id = try await bot.send(chatID: chat, text: PhoneText.approval(request),
                                        buttons: PhoneText.approvalButtons(token: request.token))
            if waiting[request.token] != nil { messageIDs[request.token] = id }
        } catch {
            Log.phone.error("approval message not sent: \(String(describing: error), privacy: .public)")
            _ = desk.withdraw(requestID: request.id)
            resolve(request.token, .none)
        }
    }

    private func resolve(_ token: String, _ decision: BridgeDecision) {
        messageIDs[token] = nil
        waiting.removeValue(forKey: token)?.resume(returning: decision)
    }

    /// Called every few seconds: requests nobody answered go back to the Mac.
    public func tick() async {
        for request in desk.expire(at: now()) { await handBack(request) }
    }

    public func sessionEnded(_ sessionID: String) async {
        for request in desk.close(sessionID: sessionID) { await handBack(request) }
    }

    /// Before quitting: nothing may be left waiting on the phone.
    public func shutdown() async {
        for request in desk.pending {
            _ = desk.withdraw(requestID: request.id)
            await handBack(request)
        }
        handBackAll()
    }

    private func handBack(_ request: ApprovalRequest) async {
        let messageID = messageIDs[request.token]
        resolve(request.token, .none)
        if let bot, let chat = pairing.pairedChatID, let messageID {
            try? await bot.edit(chatID: chat, messageID: messageID, text: PhoneText.expired(request))
        }
    }

    private func handBackAll() {
        for request in desk.pending { _ = desk.withdraw(requestID: request.id) }
        for token in Array(waiting.keys) { resolve(token, .none) }
    }

    // MARK: - Incoming

    /// One long poll. Throws on network or API errors so the caller can back off.
    public func pollOnce(wait: Int) async throws {
        guard let bot else { return }
        let updates = try await bot.updates(offset: offset, wait: wait)
        offset = TelegramAPI.nextOffset(after: updates, current: offset)
        await process(updates)
    }

    public func process(_ updates: [TelegramUpdate]) async {
        for update in updates {
            if case .waiting = pairing.state, case .message(let message) = update.content {
                await pair(message)
                continue
            }
            guard let chat = pairing.pairedChatID,
                  let command = PhoneCommand.parse(update, pairedChatID: chat) else { continue }
            await run(command, chat: chat)
        }
    }

    private func pair(_ message: TelegramMessage) async {
        let result = pairing.receive(message, at: now())
        let reply: String?
        switch result {
        case .paired(let chat):
            onPairingChange(chat)
            reply = "✅ Connected to Overnight.\n\n" + PhoneText.help
        case .wrongCode(let left): reply = "That code doesn't match. \(left) tries left."
        case .tooManyAttempts: reply = "Too many wrong codes. Start pairing again on the Mac."
        case .expired: reply = "That code has expired. Start pairing again on the Mac."
        case .ignored, .notWaiting: reply = nil
        }
        if let reply, message.chatType == "private" { await say(reply, to: message.chatID) }
    }

    private func run(_ command: PhoneCommand, chat: Int64) async {
        switch command {
        case .answer(let token, let answer, let callbackID, let messageID):
            let result = desk.answer(token: token, answer, at: now())
            if case .decided(let request, let answer) = result {
                let sentID = messageIDs[token]
                resolve(token, answer == .allow ? .allow : .deny)
                if let id = messageID ?? sentID {
                    try? await bot?.edit(chatID: chat, messageID: id, text: PhoneText.decided(request, answer))
                }
            }
            try? await bot?.answerCallback(id: callbackID, text: PhoneText.tapResult(result))
        case .unreadableButton(let callbackID):
            try? await bot?.answerCallback(id: callbackID, text: PhoneText.tapResult(.unknown))
        case .status:
            await say(await statusText(), to: chat)
        case .pause:
            await setPaused(true)
            await say("⏸ Paused. Your Mac sleeps normally. Send /resume to undo.", to: chat)
        case .resume:
            await setPaused(false)
            await say("▶️ Resumed. Overnight keeps your Mac awake while agents work.", to: chat)
        case .help:
            await say(PhoneText.help, to: chat)
        }
    }

    // MARK: - Outgoing

    /// Best effort: notifications are never worth an error.
    public func notify(_ text: String) async {
        guard let chat = pairing.pairedChatID else {
            Log.phone.info("notification skipped: no phone paired")
            return
        }
        await say(text, to: chat)
    }

    private func say(_ text: String, to chat: Int64) async {
        guard let bot else { return }
        do {
            _ = try await bot.send(chatID: chat, text: text, buttons: nil)
            Log.phone.info("message sent")
        } catch {
            Log.phone.error("message not sent: \(String(describing: error), privacy: .public)")
        }
    }

    /// Long-polls until cancelled, backing off after errors.
    public func run() async {
        var failures = 0
        while !Task.isCancelled {
            do {
                try await pollOnce(wait: 50)
                failures = 0
                if bot == nil { try? await Task.sleep(for: .seconds(2)) }
            } catch {
                Log.phone.error("polling failed: \(String(describing: error), privacy: .public)")
                failures += 1
                var delay = min(60, 2 << min(failures, 5))
                if case TelegramError.api(_, _, let retryAfter?) = error { delay = max(delay, retryAfter) }
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }
}
