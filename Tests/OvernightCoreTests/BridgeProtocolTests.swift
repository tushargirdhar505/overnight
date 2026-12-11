import Foundation
import Testing
@testable import OvernightCore

@Suite("Bridge wire protocol")
struct BridgeProtocolTests {

    // MARK: - Framing: one JSON object per line

    @Test("A request survives encode → decode unchanged")
    func requestRoundTrip() throws {
        let request = BridgeRequest(id: "req-1", payload: #"{"session_id":"s1","hook_event_name":"Stop"}"#)
        let line = try BridgeProtocol.encode(request)
        let decoded = try BridgeProtocol.decodeRequest(line.dropLast())
        #expect(decoded == request)
        #expect(decoded.version == BridgeProtocol.version)
    }

    @Test("Encoded messages end in exactly one newline, even if the payload contains newlines")
    func singleLine() throws {
        let request = BridgeRequest(id: "r", payload: "line one\nline two\n")
        let line = try BridgeProtocol.encode(request)
        #expect(line.last == UInt8(ascii: "\n"))
        #expect(line.filter { $0 == UInt8(ascii: "\n") }.count == 1)
    }

    @Test("Responses decode for every decision", arguments: [
        BridgeDecision.allow, .deny, .ask, .none,
    ])
    func responseDecisions(decision: BridgeDecision) throws {
        let response = BridgeResponse(id: "r", decision: decision, reason: "because")
        let decoded = try BridgeProtocol.decodeResponse(try BridgeProtocol.encode(response).dropLast())
        #expect(decoded == response)
    }

    // MARK: - Rejection

    @Test("An unknown decision is malformed, never guessed")
    func unknownDecision() {
        let line = Data(#"{"v":1,"id":"r","decision":"yolo"}"#.utf8)
        #expect(throws: BridgeProtocolError.malformed) { try BridgeProtocol.decodeResponse(line) }
    }

    @Test("Garbage is malformed")
    func garbage() {
        #expect(throws: BridgeProtocolError.malformed) { try BridgeProtocol.decodeRequest(Data("nope".utf8)) }
    }

    @Test("A different protocol version is rejected")
    func wrongVersion() {
        let line = Data(#"{"v":99,"id":"r","payload":"{}"}"#.utf8)
        #expect(throws: BridgeProtocolError.unsupportedVersion(99)) { try BridgeProtocol.decodeRequest(line) }
    }

    @Test("Messages over the size limit are refused when encoding")
    func tooLargeEncode() {
        let huge = String(repeating: "x", count: BridgeProtocol.maxLineBytes)
        #expect(throws: BridgeProtocolError.tooLarge) {
            try BridgeProtocol.encode(BridgeRequest(id: "r", payload: huge))
        }
    }

    @Test("Messages over the size limit are refused when decoding")
    func tooLargeDecode() {
        let huge = Data(repeating: UInt8(ascii: "x"), count: BridgeProtocol.maxLineBytes + 1)
        #expect(throws: BridgeProtocolError.tooLarge) { try BridgeProtocol.decodeRequest(huge) }
    }
}

@Suite("Hook output for Claude Code")
struct HookOutputTests {

    private func json(_ output: HookOutput) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(output.stdout.utf8)) as? [String: Any])
    }

    private func decision(_ output: HookOutput) throws -> [String: Any] {
        try #require(try json(output)["hookSpecificOutput"] as? [String: Any])
    }

    @Test("PreToolUse decisions become Claude Code's permissionDecision", arguments: [
        (BridgeDecision.allow, "allow"), (.deny, "deny"), (.ask, "ask"),
    ])
    func preToolUseDecision(decision d: BridgeDecision, expected: String) throws {
        let out = HookOutput.forDecision(d, reason: "from phone", eventKind: .preToolUse)
        let inner = try decision(out)
        #expect(out.exitCode == 0)
        #expect(inner["hookEventName"] as? String == "PreToolUse")
        #expect(inner["permissionDecision"] as? String == expected)
        #expect(inner["permissionDecisionReason"] as? String == "from phone")
    }

    @Test("A decision without a reason omits the reason field")
    func noReason() throws {
        let inner = try decision(HookOutput.forDecision(.deny, reason: nil, eventKind: .preToolUse))
        #expect(inner["permissionDecisionReason"] == nil)
    }

    @Test("'none' prints nothing, so Claude Code behaves normally")
    func noneIsSilent() {
        let out = HookOutput.forDecision(.none, reason: nil, eventKind: .preToolUse)
        #expect(out.stdout.isEmpty)
        #expect(out.exitCode == 0)
    }

    @Test("Decisions are ignored for events that are not PreToolUse", arguments: [
        HookEventKind.stop, .sessionStart, .postToolUse, .notification,
    ])
    func onlyPreToolUseDecides(kind: HookEventKind) {
        let out = HookOutput.forDecision(.allow, reason: nil, eventKind: kind)
        #expect(out.stdout.isEmpty)
        #expect(out.exitCode == 0)
    }

    @Test("Every failure falls back to normal behaviour, never to allow", arguments: [
        BridgeOutcome.appUnavailable, .timedOut, .protocolError,
    ])
    func failSafe(outcome: BridgeOutcome) {
        let out = HookOutput.from(outcome, eventKind: .preToolUse)
        #expect(out.stdout.isEmpty)
        #expect(out.exitCode == 0)
        #expect(!out.stdout.contains("allow"))
    }

    @Test("A real response is passed through")
    func responsePassThrough() throws {
        let outcome = BridgeOutcome.response(BridgeResponse(id: "r", decision: .deny, reason: "paused"))
        let inner = try decision(HookOutput.from(outcome, eventKind: .preToolUse))
        #expect(inner["permissionDecision"] as? String == "deny")
    }

    // MARK: - PermissionRequest (phone approvals)

    @Test("Allow on PermissionRequest becomes decision.behavior allow")
    func permissionAllow() throws {
        let inner = try decision(HookOutput.forDecision(.allow, reason: "Allowed from phone",
                                                        eventKind: .permissionRequest))
        #expect(inner["hookEventName"] as? String == "PermissionRequest")
        let d = try #require(inner["decision"] as? [String: Any])
        #expect(d["behavior"] as? String == "allow")
        // "message" is only valid for deny.
        #expect(d["message"] == nil)
        #expect(inner["permissionDecision"] == nil)
    }

    @Test("Deny on PermissionRequest tells Claude why and does not stop it")
    func permissionDeny() throws {
        let inner = try decision(HookOutput.forDecision(.deny, reason: "Denied from phone",
                                                        eventKind: .permissionRequest))
        let d = try #require(inner["decision"] as? [String: Any])
        #expect(d["behavior"] as? String == "deny")
        #expect(d["message"] as? String == "Denied from phone")
        #expect(d["interrupt"] == nil)
    }

    @Test("Ask and none on PermissionRequest print nothing, so the Mac shows its normal dialog",
          arguments: [BridgeDecision.ask, .none])
    func permissionPassThrough(d: BridgeDecision) {
        let out = HookOutput.forDecision(d, reason: "x", eventKind: .permissionRequest)
        #expect(out == .passThrough)
    }

    @Test("PermissionRequest failures fall back to the Mac's dialog", arguments: [
        BridgeOutcome.appUnavailable, .timedOut, .protocolError,
    ])
    func permissionFailSafe(outcome: BridgeOutcome) {
        #expect(HookOutput.from(outcome, eventKind: .permissionRequest) == .passThrough)
    }
}
