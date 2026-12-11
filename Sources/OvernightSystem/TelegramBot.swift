import Foundation
import OvernightCore

/// Posts a JSON body and returns the response body, whatever the HTTP status
/// (Telegram explains its errors in JSON).
public protocol HTTPPosting: Sendable {
    func post(_ url: URL, body: Data, timeout: Duration) async throws -> Data
}

public struct URLSessionPoster: HTTPPosting {
    private let session: URLSession

    public init(protocolClasses: [AnyClass]? = nil) {
        session = URLSession(configuration: Self.configuration(protocolClasses: protocolClasses))
    }

    /// No cookies, no cache, nothing written to disk.
    static func configuration(protocolClasses: [AnyClass]?) -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        if let protocolClasses { config.protocolClasses = protocolClasses }
        return config
    }

    public func post(_ url: URL, body: Data, timeout: Duration) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: Double(timeout.components.seconds))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await session.data(for: request).0
    }
}

/// A Telegram bot, by token. Errors never include the token.
public struct TelegramBot: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public struct InvalidToken: Error {}

    /// Ordinary requests; long polls add their own wait on top.
    public static let requestTimeout: Duration = .seconds(15)

    private let token: String
    private let http: HTTPPosting

    public init(token: String, http: HTTPPosting = URLSessionPoster()) throws {
        guard TelegramAPI.isValidToken(token) else { throw InvalidToken() }
        self.token = token
        self.http = http
    }

    public var description: String { "TelegramBot(token: hidden)" }
    public var debugDescription: String { description }

    public func username() async throws -> String {
        try TelegramAPI.parseUsername(await call("getMe", Data("{}".utf8)))
    }

    /// Waits up to `wait` seconds on Telegram's side for something new.
    public func updates(offset: Int64?, wait: Int) async throws -> [TelegramUpdate] {
        try TelegramAPI.parseUpdates(await call("getUpdates", TelegramAPI.getUpdates(offset: offset, timeout: wait),
                                                timeout: .seconds(wait) + Self.requestTimeout))
    }

    public func send(chatID: Int64, text: String, buttons: [[TelegramButton]]? = nil) async throws -> Int64 {
        try TelegramAPI.parseSentMessageID(await call("sendMessage",
                                                      TelegramAPI.sendMessage(chatID: chatID, text: text, buttons: buttons)))
    }

    public func edit(chatID: Int64, messageID: Int64, text: String) async throws {
        _ = try TelegramAPI.result(await call("editMessageText",
                                              TelegramAPI.editMessage(chatID: chatID, messageID: messageID, text: text)))
    }

    public func answerCallback(id: String, text: String) async throws {
        _ = try TelegramAPI.result(await call("answerCallbackQuery", TelegramAPI.answerCallback(id: id, text: text)))
    }

    private func call(_ method: String, _ body: Data, timeout: Duration = requestTimeout) async throws -> Data {
        guard let url = TelegramAPI.url(token: token, method: method) else { throw TelegramError.malformed }
        do {
            return try await http.post(url, body: body, timeout: timeout)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TelegramError.network
        }
    }
}
