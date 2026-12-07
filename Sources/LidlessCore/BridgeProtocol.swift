import Foundation

/// The bridge ↔ app protocol: one JSON object per line ("JSON Lines") over a Unix socket.
///
///   bridge → app   {"v":1,"id":"<uuid>","payload":"<raw hook JSON>"}\n
///   app → bridge   {"v":1,"id":"<uuid>","decision":"allow|deny|ask|none","reason":"…"}\n
public enum BridgeProtocol {
    public static let version = 1
    /// Hard cap on a single message, so a bad peer can't make us buffer forever.
    public static let maxLineBytes = 1_048_576

    public static func encode<T: Encodable>(_ message: T) throws -> Data {
        // JSONEncoder escapes newlines inside strings, so the only raw "\n" is the terminator.
        var data = try JSONEncoder().encode(message)
        guard data.count + 1 <= maxLineBytes else { throw BridgeProtocolError.tooLarge }
        data.append(UInt8(ascii: "\n"))
        return data
    }

    public static func decodeRequest<D: DataProtocol>(_ line: D) throws -> BridgeRequest {
        try decode(BridgeRequest.self, from: line)
    }

    public static func decodeResponse<D: DataProtocol>(_ line: D) throws -> BridgeResponse {
        try decode(BridgeResponse.self, from: line)
    }

    private struct VersionProbe: Decodable { let v: Int }

    private static func decode<T: Decodable, D: DataProtocol>(_ type: T.Type, from line: D) throws -> T {
        guard line.count <= maxLineBytes else { throw BridgeProtocolError.tooLarge }
        let data = Data(line)
        guard let probe = try? JSONDecoder().decode(VersionProbe.self, from: data) else {
            throw BridgeProtocolError.malformed
        }
        guard probe.v == version else { throw BridgeProtocolError.unsupportedVersion(probe.v) }
        guard let message = try? JSONDecoder().decode(T.self, from: data) else {
            throw BridgeProtocolError.malformed
        }
        return message
    }
}

public enum BridgeProtocolError: Error, Equatable {
    case malformed
    case tooLarge
    case unsupportedVersion(Int)
}

public struct BridgeRequest: Codable, Equatable, Sendable {
    public let version: Int
    public let id: String
    /// The hook JSON exactly as the agent sent it. The app parses it with `HookEvent.parse`.
    public let payload: String

    public init(id: String, payload: String) {
        self.version = BridgeProtocol.version
        self.id = id
        self.payload = payload
    }

    enum CodingKeys: String, CodingKey { case version = "v", id, payload }
}

public enum BridgeDecision: String, Codable, Sendable {
    case allow, deny, ask
    /// No opinion: the agent applies its own normal behaviour.
    case none
}

public struct BridgeResponse: Codable, Equatable, Sendable {
    public let version: Int
    public let id: String
    public let decision: BridgeDecision
    public let reason: String?

    public init(id: String, decision: BridgeDecision, reason: String? = nil) {
        self.version = BridgeProtocol.version
        self.id = id
        self.decision = decision
        self.reason = reason
    }

    enum CodingKeys: String, CodingKey { case version = "v", id, decision, reason }
}

/// What happened when the bridge tried to reach the app.
public enum BridgeOutcome: Equatable, Sendable {
    case response(BridgeResponse)
    /// No socket, or nothing listening: the app isn't running.
    case appUnavailable
    /// The app didn't answer in time.
    case timedOut
    /// The app answered with something we couldn't understand.
    case protocolError
}
