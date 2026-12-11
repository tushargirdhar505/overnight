import Foundation

/// App → root helper. Sent as small versioned JSON, so the same messages work over
/// XPC (as Data) and in tests without any XPC at all.
public enum HelperRequest: Equatable, Sendable {
    /// Keep the Mac awake for this long unless renewed. The helper clamps it.
    case keepAwake(leaseSeconds: Int)
    case allowSleep
    case status
}

/// Root helper → app.
public struct HelperReply: Codable, Equatable, Sendable {
    /// What is actually applied right now (pmset), not what was asked for.
    public var sleepDisabled: Bool
    public var leaseRemainingSeconds: Int?
    public var refused: RefusalReason?
    public var error: String?

    public init(sleepDisabled: Bool, leaseRemainingSeconds: Int? = nil,
                refused: RefusalReason? = nil, error: String? = nil) {
        self.sleepDisabled = sleepDisabled
        self.leaseRemainingSeconds = leaseRemainingSeconds
        self.refused = refused
        self.error = error
    }
}

public enum HelperMessages {
    public static let version = 1

    private struct WireRequest: Codable {
        var v: Int
        var type: String
        var lease: Int?
    }

    private struct WireReply: Codable {
        var v: Int
        var reply: HelperReply
    }

    public static func encode(_ request: HelperRequest) throws -> Data {
        let wire: WireRequest = switch request {
        case .keepAwake(let seconds): WireRequest(v: version, type: "keepAwake", lease: seconds)
        case .allowSleep: WireRequest(v: version, type: "allowSleep")
        case .status: WireRequest(v: version, type: "status")
        }
        return try JSONEncoder().encode(wire)
    }

    public static func decodeRequest(_ data: Data) throws -> HelperRequest {
        let wire = try JSONDecoder().decode(WireRequest.self, from: data)
        guard wire.v == version else { throw BridgeProtocolError.unsupportedVersion(wire.v) }
        switch (wire.type, wire.lease) {
        case ("keepAwake", let lease?): return .keepAwake(leaseSeconds: lease)
        case ("allowSleep", _): return .allowSleep
        case ("status", _): return .status
        default: throw BridgeProtocolError.malformed
        }
    }

    public static func encode(_ reply: HelperReply) throws -> Data {
        try JSONEncoder().encode(WireReply(v: version, reply: reply))
    }

    public static func decodeReply(_ data: Data) throws -> HelperReply {
        let wire = try JSONDecoder().decode(WireReply.self, from: data)
        guard wire.v == version else { throw BridgeProtocolError.unsupportedVersion(wire.v) }
        return wire.reply
    }
}
