import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

let testBotToken = "123456789:AAH-abcdefghijklmnopqrstuvwxyz012345"

/// Records requests and replies from a script.
final class FakeHTTP: HTTPPosting, @unchecked Sendable {
    struct Call: Equatable {
        let url: URL
        let body: Data
        let timeout: Duration
    }
    private let lock = NSLock()
    private var _calls: [Call] = []
    private var replies: [Result<Data, Error>] = []

    var calls: [Call] { lock.withLock { _calls } }
    func reply(_ json: String) { lock.withLock { replies.append(.success(Data(json.utf8))) } }
    func fail(_ error: Error) { lock.withLock { replies.append(.failure(error)) } }

    func post(_ url: URL, body: Data, timeout: Duration) async throws -> Data {
        let next: Result<Data, Error>? = lock.withLock {
            _calls.append(Call(url: url, body: body, timeout: timeout))
            return replies.isEmpty ? nil : replies.removeFirst()
        }
        guard let next else { throw URLError(.cannotConnectToHost) }
        return try next.get()
    }

    func body(_ i: Int) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: calls[i].body) as? [String: Any])
    }
}

@Suite("Telegram bot client")
struct TelegramBotTests {
    private func bot(_ http: FakeHTTP) throws -> TelegramBot {
        try TelegramBot(token: testBotToken, http: http)
    }

    @Test("A token in the wrong format is refused before any network use")
    func badToken() {
        #expect(throws: TelegramBot.InvalidToken.self) { try TelegramBot(token: "nope", http: FakeHTTP()) }
    }

    @Test("getMe returns the bot's username")
    func getMe() async throws {
        let http = FakeHTTP()
        http.reply(#"{"ok":true,"result":{"id":1,"is_bot":true,"first_name":"L","username":"my_overnight_bot"}}"#)
        #expect(try await bot(http).username() == "my_overnight_bot")
        #expect(http.calls[0].url.absoluteString == "https://api.telegram.org/bot\(testBotToken)/getMe")
    }

    @Test("getUpdates long-polls, and the network timeout outlasts Telegram's")
    func getUpdates() async throws {
        let http = FakeHTTP()
        http.reply(#"{"ok":true,"result":[{"update_id":4}]}"#)
        let updates = try await bot(http).updates(offset: 4, wait: 30)
        #expect(updates.map(\.updateID) == [4])
        #expect(http.calls[0].url.lastPathComponent == "getUpdates")
        #expect(try http.body(0)["offset"] as? Int == 4)
        #expect(try http.body(0)["timeout"] as? Int == 30)
        #expect(http.calls[0].timeout > .seconds(30))
    }

    @Test("send returns the new message's id; edit and answer post the right bodies")
    func sendEditAnswer() async throws {
        let http = FakeHTTP()
        http.reply(#"{"ok":true,"result":{"message_id":77,"chat":{"id":42}}}"#)
        http.reply(#"{"ok":true,"result":true}"#)
        http.reply(#"{"ok":true,"result":true}"#)
        let b = try bot(http)
        #expect(try await b.send(chatID: 42, text: "hi", buttons: PhoneText.approvalButtons(token: "t")) == 77)
        try await b.edit(chatID: 42, messageID: 77, text: "done")
        try await b.answerCallback(id: "cb", text: "Allowed")
        #expect(http.calls.map(\.url.lastPathComponent) == ["sendMessage", "editMessageText", "answerCallbackQuery"])
        #expect(try http.body(1)["message_id"] as? Int == 77)
        #expect(try http.body(2)["callback_query_id"] as? String == "cb")
    }

    @Test("Telegram's error replies come back as API errors")
    func apiErrors() async throws {
        let http = FakeHTTP()
        http.reply(#"{"ok":false,"error_code":401,"description":"Unauthorized"}"#)
        await #expect(throws: TelegramError.api(code: 401, description: "Unauthorized", retryAfter: nil)) {
            try await bot(http).username()
        }
    }

    @Test("Network errors never carry the token (URLs in errors would leak it into logs)")
    func networkErrorsHideToken() async throws {
        let http = FakeHTTP()
        http.fail(URLError(.notConnectedToInternet, userInfo: [
            NSURLErrorFailingURLStringErrorKey: "https://api.telegram.org/bot\(testBotToken)/getMe",
        ]))
        do {
            _ = try await bot(http).username()
            Issue.record("expected an error")
        } catch {
            #expect(error as? TelegramError == .network)
            #expect(!"\(error)".contains("AAH-"))
            #expect(!String(reflecting: error).contains("AAH-"))
        }
    }

    @Test("Bots never show the token when printed")
    func descriptionHidesToken() throws {
        let b = try bot(FakeHTTP())
        #expect(!"\(b)".contains("AAH-"))
        #expect(!String(reflecting: b).contains("AAH-"))
    }
}

/// The real URLSession poster, against a stubbed network.
@Suite("HTTP poster", .serialized)
struct URLSessionPosterTests {
    @Test("Posts JSON and returns the body, even for error statuses")
    func posts() async throws {
        StubProtocol.handler = { request in
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.timeoutInterval == 12)
            return (400, Data(#"{"ok":false}"#.utf8))
        }
        let poster = URLSessionPoster(protocolClasses: [StubProtocol.self])
        let data = try await poster.post(URL(string: "https://api.telegram.org/botX/getMe")!,
                                         body: Data("{}".utf8), timeout: .seconds(12))
        #expect(String(decoding: data, as: UTF8.self) == #"{"ok":false}"#)
        #expect(StubProtocol.lastBody == Data("{}".utf8))
    }

    @Test("Stores no cookies and caches nothing")
    func ephemeral() {
        let config = URLSessionPoster.configuration(protocolClasses: nil)
        #expect(config.httpCookieStorage == nil)
        #expect(config.urlCache == nil)
        #expect(config.requestCachePolicy == .reloadIgnoringLocalCacheData)
    }
}

final class StubProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) -> (Int, Data))?
    nonisolated(unsafe) static var lastBody: Data?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastBody = request.httpBody ?? request.httpBodyStream.map { stream in
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            return data
        }
        let (status, body) = Self.handler?(request) ?? (500, Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
