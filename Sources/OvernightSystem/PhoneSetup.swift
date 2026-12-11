import Foundation
import OvernightCore

/// The "Connect phone" steps: check the bot token with Telegram, keep it in the Keychain,
/// hand the bot to PhoneLink and start pairing.
public struct PhoneSetup: Sendable {
    public enum Failure: Error, Equatable, Sendable {
        case badFormat, rejected, network, keychain

        public var message: String {
            switch self {
            case .badFormat: "That doesn't look like a bot token. Copy the whole token BotFather sent (numbers, a colon, then letters)."
            case .rejected: "Telegram didn't accept that token. Check it, or ask BotFather for a new one with /token."
            case .network: "Couldn't reach Telegram. Check your internet connection and try again."
            case .keychain: "Couldn't save the token in your Keychain."
            }
        }
    }

    public struct Connected: Equatable, Sendable {
        public let username: String
        public let code: String
        /// Opens the bot in Telegram and sends `/start CODE` with one tap.
        public let link: URL
    }

    public static let keychainService = "tech.tushargirdhar.overnight"
    public static let keychainAccount = "telegram-bot-token"

    private let store: SecretStore
    private let link: PhoneLink
    private let makeBot: @Sendable (String) throws -> TelegramBot

    public init(store: SecretStore, link: PhoneLink,
                makeBot: @escaping @Sendable (String) throws -> TelegramBot = { try TelegramBot(token: $0) }) {
        self.store = store
        self.link = link
        self.makeBot = makeBot
    }

    /// The bot saved by an earlier connect, if any.
    public static func savedBot(store: SecretStore) throws -> TelegramBot? {
        guard let token = try store.read() else { return nil }
        return try? TelegramBot(token: token)
    }

    public func connect(token raw: String) async -> Result<Connected, Failure> {
        let token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let bot = try? makeBot(token) else { return .failure(.badFormat) }
        let username: String
        do {
            username = try await bot.username()
        } catch TelegramError.network {
            return .failure(.network)
        } catch {
            return .failure(.rejected)
        }
        do {
            try store.write(token)
        } catch {
            return .failure(.keychain)
        }
        await link.setBot(bot)
        guard let code = await link.beginPairing(),
              let url = Self.deepLink(username: username, code: code) else { return .failure(.rejected) }
        return .success(Connected(username: username, code: code, link: url))
    }

    /// New code for the same bot (the old one expired).
    public func restartPairing(username: String) async -> Connected? {
        guard let code = await link.beginPairing(), let url = Self.deepLink(username: username, code: code) else { return nil }
        return Connected(username: username, code: code, link: url)
    }

    public func disconnect() async {
        await link.unpair()
        await link.setBot(nil)
        try? store.delete()
    }

    static func deepLink(username: String, code: String) -> URL? {
        guard username.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return nil }
        return URL(string: "https://t.me/\(username)?start=\(code)")
    }
}
