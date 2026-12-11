import Foundation
import Testing
@testable import OvernightCore

@Suite("Approval desk")
struct ApprovalDeskTests {
    private let t0 = ContinuousClock.now
    private func at(_ seconds: Int) -> ContinuousClock.Instant { t0.advanced(by: .seconds(seconds)) }

    /// Hands out tok1, tok2, … so tests can name tokens.
    private func desk(timeout: Duration = .seconds(540)) -> ApprovalDesk {
        let counter = Counter()
        return ApprovalDesk(timeout: timeout, makeToken: { "tok\(counter.next())" })
    }

    private func permission(_ session: String = "s1", tool: String = "Bash",
                            input: String = #"{"command":"npm install"}"#,
                            cwd: String = "/Users/me/my-app") throws -> HookEvent {
        try HookEvent.parse(Data("""
        {"session_id":"\(session)","hook_event_name":"PermissionRequest","cwd":"\(cwd)",
         "tool_name":"\(tool)","tool_input":\(input)}
        """.utf8))
    }

    // MARK: - Opening

    @Test("Opening a permission request gives it a token, folder, tool and detail")
    func open() throws {
        var d = desk()
        let r = try #require(d.open(try permission(), requestID: "req-1", at: at(0)))
        #expect(r.id == "req-1")
        #expect(r.token == "tok1")
        #expect(r.sessionID == "s1")
        #expect(r.folder == "my-app")
        #expect(r.toolName == "Bash")
        #expect(r.detail == "npm install")
        #expect(r.expiresAt == at(540))
        #expect(d.pending == [r])
    }

    @Test("The detail is the command, else the file path, else the tool input")
    func detailChoice() throws {
        var d = desk()
        let edit = try #require(d.open(try permission(tool: "Edit", input: #"{"file_path":"/a/b.swift","old_string":"x"}"#),
                                       requestID: "1", at: at(0)))
        #expect(edit.detail == "/a/b.swift")
        let web = try #require(d.open(try permission(tool: "WebFetch", input: #"{"url":"https://x.dev"}"#),
                                      requestID: "2", at: at(0)))
        #expect(web.detail == #"{"url":"https://x.dev"}"#)
    }

    @Test("Only PermissionRequest events open a request")
    func onlyPermissionRequests() throws {
        var d = desk()
        let pre = try HookEvent.parse(Data(#"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"Bash"}"#.utf8))
        #expect(d.open(pre, requestID: "1", at: at(0)) == nil)
        let noTool = try HookEvent.parse(Data(#"{"session_id":"s","hook_event_name":"PermissionRequest"}"#.utf8))
        #expect(d.open(noTool, requestID: "2", at: at(0)) == nil)
        #expect(d.pending.isEmpty)
    }

    @Test("Opening the same request twice keeps the first one")
    func openTwice() throws {
        var d = desk()
        let first = d.open(try permission(), requestID: "1", at: at(0))
        let again = d.open(try permission(), requestID: "1", at: at(5))
        #expect(first == again)
        #expect(d.pending.count == 1)
    }

    @Test("Pending requests are listed oldest first")
    func pendingOrder() throws {
        var d = desk()
        _ = d.open(try permission("b"), requestID: "2", at: at(5))
        _ = d.open(try permission("a"), requestID: "1", at: at(1))
        #expect(d.pending.map(\.id) == ["1", "2"])
    }

    // MARK: - Answering

    @Test("An answer decides the request once", arguments: [ApprovalAnswer.allow, .deny])
    func answerOnce(answer: ApprovalAnswer) throws {
        var d = desk()
        let r = try #require(d.open(try permission(), requestID: "1", at: at(0)))
        #expect(d.answer(token: "tok1", answer, at: at(10)) == .decided(r, answer))
        #expect(d.pending.isEmpty)
        // A second tap, even the opposite button, changes nothing.
        #expect(d.answer(token: "tok1", .allow, at: at(11)) == .alreadyDecided(answer))
        #expect(d.answer(token: "tok1", .deny, at: at(11)) == .alreadyDecided(answer))
    }

    @Test("An unknown token decides nothing")
    func unknownToken() throws {
        var d = desk()
        _ = d.open(try permission(), requestID: "1", at: at(0))
        #expect(d.answer(token: "tok999", .allow, at: at(1)) == .unknown)
        #expect(d.answer(token: "", .allow, at: at(1)) == .unknown)
        #expect(d.pending.count == 1)
    }

    @Test("A token only answers its own request")
    func tokenIsPerRequest() throws {
        var d = desk()
        _ = d.open(try permission("a"), requestID: "1", at: at(0))
        let second = try #require(d.open(try permission("b"), requestID: "2", at: at(0)))
        #expect(d.answer(token: "tok2", .allow, at: at(1)) == .decided(second, .allow))
        #expect(d.pending.map(\.id) == ["1"])
    }

    // MARK: - Time

    @Test("Requests expire after the timeout and then go to the Mac")
    func expiry() throws {
        var d = desk(timeout: .seconds(60))
        let r = try #require(d.open(try permission(), requestID: "1", at: at(0)))
        #expect(d.expire(at: at(59)).isEmpty)
        #expect(d.expire(at: at(60)) == [r])
        #expect(d.pending.isEmpty)
        #expect(d.answer(token: "tok1", .allow, at: at(61)) == .expired)
    }

    @Test("A late tap is refused even before the expiry sweep runs")
    func lateTapBeforeSweep() throws {
        var d = desk(timeout: .seconds(60))
        _ = d.open(try permission(), requestID: "1", at: at(0))
        #expect(d.answer(token: "tok1", .allow, at: at(60)) == .expired)
        #expect(d.pending.isEmpty)
    }

    @Test("The default phone timeout leaves time for the Mac dialog before the hook gives up")
    func defaultTimeoutFits() {
        #expect(ApprovalDesk.phoneTimeout < BridgeConfig.approvalTimeout)
        #expect(ApprovalDesk.phoneTimeout >= .seconds(300))
    }

    // MARK: - Closing

    @Test("Closing a session withdraws only its requests")
    func closeSession() throws {
        var d = desk()
        let a = try #require(d.open(try permission("a"), requestID: "1", at: at(0)))
        _ = d.open(try permission("b"), requestID: "2", at: at(0))
        #expect(d.close(sessionID: "a") == [a])
        #expect(d.pending.map(\.sessionID) == ["b"])
        #expect(d.answer(token: "tok1", .allow, at: at(1)) == .expired)
    }

    @Test("Withdrawing one request by id")
    func withdraw() throws {
        var d = desk()
        let r = try #require(d.open(try permission(), requestID: "1", at: at(0)))
        #expect(d.withdraw(requestID: "1") == r)
        #expect(d.withdraw(requestID: "1") == nil)
        #expect(d.answer(token: "tok1", .deny, at: at(1)) == .expired)
    }

    @Test("Old answers are forgotten after a while, so memory stays bounded")
    func boundedHistory() throws {
        var d = desk()
        for i in 0..<(ApprovalDesk.historyLimit + 10) {
            _ = d.open(try permission(), requestID: "\(i)", at: at(0))
            _ = d.answer(token: "tok\(i + 1)", .deny, at: at(1))
        }
        #expect(d.answer(token: "tok1", .allow, at: at(2)) == .unknown)
        #expect(d.answer(token: "tok\(ApprovalDesk.historyLimit + 10)", .allow, at: at(2)) == .alreadyDecided(.deny))
    }

    @Test("Real tokens are random, URL-safe and fit in Telegram's 64-byte button data")
    func realTokens() {
        let tokens = (0..<50).map { _ in ApprovalDesk.randomToken() }
        #expect(Set(tokens).count == 50)
        for t in tokens {
            #expect(t.count >= 22)
            #expect(t.utf8.count + 2 <= 64)
            #expect(t.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        }
    }
}

@Suite("Approval routing")
struct ApprovalRouteTests {
    private func route(tool: String = "Bash", paired: Bool = true, enabled: Bool = true,
                       lidClosed: Bool = false, idle: Double = 0, locked: Bool = false) -> ApprovalRoute {
        ApprovalRoute.decide(toolName: tool, phonePaired: paired, enabled: enabled,
                             lidClosed: lidClosed, idleSeconds: idle, screenLocked: locked)
    }

    @Test("Away from the Mac, approvals go to the phone")
    func awayGoesToPhone() {
        #expect(route(lidClosed: true) == .phone)
        #expect(route(locked: true) == .phone)
        #expect(route(idle: ApprovalRoute.awayAfterIdleSeconds) == .phone)
    }

    @Test("At the Mac, the normal dialog is quicker")
    func atMac() {
        #expect(route() == .mac(.userAtMac))
        #expect(route(idle: ApprovalRoute.awayAfterIdleSeconds - 1) == .mac(.userAtMac))
    }

    @Test("No phone paired, or approvals turned off, means the Mac")
    func notPairedOrOff() {
        #expect(route(paired: false, lidClosed: true) == .mac(.notPaired))
        #expect(route(enabled: false, lidClosed: true) == .mac(.turnedOff))
    }

    @Test("Tools that need more than yes or no stay on the Mac", arguments: ["AskUserQuestion", "ExitPlanMode"])
    func toolsNeedingMac(tool: String) {
        #expect(route(tool: tool, lidClosed: true) == .mac(.toolNeedsMac))
    }
}

/// A thread-safe counter for token generators in tests.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { value += 1; return value } }
}
