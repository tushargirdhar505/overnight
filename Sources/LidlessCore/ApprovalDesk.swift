import Foundation
import Security

public enum ApprovalAnswer: String, Equatable, Sendable {
    case allow, deny
}

/// A permission request waiting for a tap on the phone.
public struct ApprovalRequest: Equatable, Sendable {
    /// The bridge request id: the hook that is waiting for this answer.
    public let id: String
    /// Random and secret; carried in the phone's buttons. Knowing it is what lets a tap decide.
    public let token: String
    public let sessionID: String
    /// The project folder's name, for the message.
    public let folder: String?
    public let toolName: String
    /// What the tool wants to do: the command, else the file, else its input.
    public let detail: String
    public let openedAt: ContinuousClock.Instant
    public let expiresAt: ContinuousClock.Instant
}

public enum AnswerResult: Equatable, Sendable {
    case decided(ApprovalRequest, ApprovalAnswer)
    /// Someone already answered (a double tap, or both buttons).
    case alreadyDecided(ApprovalAnswer)
    /// Too late: it timed out or was withdrawn, so the Mac handles it.
    case expired
    case unknown
}

/// Keeps track of approvals sent to the phone. Pure logic: the caller supplies the time,
/// sends the messages and wakes the waiting hook.
///
/// Every request can be decided once. A tap only counts if it carries the request's token,
/// arrives before the request expires, and the request is still open.
public struct ApprovalDesk: Sendable {
    /// How long the phone has to answer. After that the hook prints nothing and Claude Code
    /// shows its normal dialog on the Mac, well before the bridge's own deadline.
    public static let phoneTimeout: Duration = .seconds(540)
    /// How many finished requests are remembered for "already decided" replies.
    public static let historyLimit = 200

    private enum Outcome: Equatable { case decided(ApprovalAnswer), expired }

    private let timeout: Duration
    private let makeToken: @Sendable () -> String
    private var open: [String: ApprovalRequest] = [:]          // by token
    private var history: [String: Outcome] = [:]               // by token
    private var historyOrder: [String] = []

    public init(timeout: Duration = phoneTimeout, makeToken: @escaping @Sendable () -> String = randomToken) {
        self.timeout = timeout
        self.makeToken = makeToken
    }

    public var pending: [ApprovalRequest] {
        open.values.sorted { ($0.openedAt, $0.id) < ($1.openedAt, $1.id) }
    }

    /// Returns nil for anything that is not a permission request with a tool name.
    public mutating func open(_ event: HookEvent, requestID: String,
                              at time: ContinuousClock.Instant) -> ApprovalRequest? {
        guard event.kind == .permissionRequest, let tool = event.toolName, !tool.isEmpty else { return nil }
        if let existing = open.values.first(where: { $0.id == requestID }) { return existing }

        let request = ApprovalRequest(
            id: requestID,
            token: makeToken(),
            sessionID: event.sessionID,
            folder: event.cwd.map { URL(fileURLWithPath: $0).lastPathComponent },
            toolName: tool,
            detail: event.command ?? event.filePath ?? event.toolInputJSON ?? "",
            openedAt: time,
            expiresAt: time.advanced(by: timeout))
        open[request.token] = request
        return request
    }

    public mutating func answer(token: String, _ answer: ApprovalAnswer,
                                at time: ContinuousClock.Instant) -> AnswerResult {
        if let request = open[token] {
            guard time < request.expiresAt else {
                finish(token, .expired)
                return .expired
            }
            finish(token, .decided(answer))
            return .decided(request, answer)
        }
        switch history[token] {
        case .decided(let earlier): return .alreadyDecided(earlier)
        case .expired: return .expired
        case nil: return .unknown
        }
    }

    /// Removes and returns the requests whose time is up, oldest first.
    public mutating func expire(at time: ContinuousClock.Instant) -> [ApprovalRequest] {
        let due = pending.filter { time >= $0.expiresAt }
        for request in due { finish(request.token, .expired) }
        return due
    }

    /// The session stopped or ended while waiting: its requests are no longer needed.
    public mutating func close(sessionID: String) -> [ApprovalRequest] {
        let closing = pending.filter { $0.sessionID == sessionID }
        for request in closing { finish(request.token, .expired) }
        return closing
    }

    /// The hook gave up or the request went to the Mac some other way.
    public mutating func withdraw(requestID: String) -> ApprovalRequest? {
        guard let request = open.values.first(where: { $0.id == requestID }) else { return nil }
        finish(request.token, .expired)
        return request
    }

    private mutating func finish(_ token: String, _ outcome: Outcome) {
        open[token] = nil
        history[token] = outcome
        historyOrder.append(token)
        if historyOrder.count > Self.historyLimit {
            history[historyOrder.removeFirst()] = nil
        }
    }

    /// 16 random bytes, base64url without padding (22 characters).
    public static func randomToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        precondition(status == errSecSuccess, "No secure random numbers")
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Where a permission request should be answered.
public enum ApprovalRoute: Equatable, Sendable {
    case phone
    case mac(Reason)

    public enum Reason: Equatable, Sendable {
        case notPaired, turnedOff, toolNeedsMac, userAtMac
    }

    /// No keyboard or mouse for this long counts as away.
    public static let awayAfterIdleSeconds: Double = 120
    /// These need a real answer (choices, a plan review), not just allow or deny.
    public static let toolsNeedingMac: Set<String> = ["AskUserQuestion", "ExitPlanMode"]

    /// While the hook waits for the phone, the Mac shows nothing, so only use the phone
    /// when nobody is at the Mac.
    public static func decide(toolName: String, phonePaired: Bool, enabled: Bool,
                              lidClosed: Bool, idleSeconds: Double, screenLocked: Bool,
                              awayAfterIdleSeconds: Double = ApprovalRoute.awayAfterIdleSeconds) -> ApprovalRoute {
        guard phonePaired else { return .mac(.notPaired) }
        guard enabled else { return .mac(.turnedOff) }
        guard !toolsNeedingMac.contains(toolName) else { return .mac(.toolNeedsMac) }
        return isAway(lidClosed: lidClosed, idleSeconds: idleSeconds, screenLocked: screenLocked,
                      awayAfterIdleSeconds: awayAfterIdleSeconds)
            ? .phone : .mac(.userAtMac)
    }

    public static func isAway(lidClosed: Bool, idleSeconds: Double, screenLocked: Bool,
                              awayAfterIdleSeconds: Double = ApprovalRoute.awayAfterIdleSeconds) -> Bool {
        lidClosed || screenLocked || idleSeconds >= awayAfterIdleSeconds
    }
}
