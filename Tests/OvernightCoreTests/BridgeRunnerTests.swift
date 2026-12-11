import Foundation
import Testing
@testable import OvernightCore

@Suite("Bridge config")
struct BridgeConfigTests {

    private let home = "/Users/me"

    @Test("Default socket lives in the user's Application Support folder")
    func defaultSocket() {
        let config = BridgeConfig.resolve(arguments: [], environment: [:], homeDirectory: home)
        #expect(config.socketPath == "/Users/me/Library/Application Support/Overnight/bridge.sock")
        #expect(config.timeoutOverride == nil)
    }

    @Test("OVERNIGHT_SOCKET overrides the default")
    func envSocket() {
        let config = BridgeConfig.resolve(arguments: [], environment: ["OVERNIGHT_SOCKET": "/tmp/x.sock"],
                                          homeDirectory: home)
        #expect(config.socketPath == "/tmp/x.sock")
    }

    @Test("--socket beats OVERNIGHT_SOCKET")
    func flagBeatsEnv() {
        let config = BridgeConfig.resolve(arguments: ["--socket", "/tmp/flag.sock"],
                                          environment: ["OVERNIGHT_SOCKET": "/tmp/env.sock"],
                                          homeDirectory: home)
        #expect(config.socketPath == "/tmp/flag.sock")
    }

    @Test("--timeout accepts decimal seconds")
    func timeoutFlag() {
        let config = BridgeConfig.resolve(arguments: ["--timeout", "0.25"], environment: [:], homeDirectory: home)
        #expect(config.timeoutOverride == .milliseconds(250))
        #expect(config.timeout(for: .preToolUse) == .milliseconds(250))
        #expect(config.timeout(for: .stop) == .milliseconds(250))
    }

    @Test("Bad or missing values are ignored, never fatal", arguments: [
        ["--timeout", "abc"], ["--timeout", "-1"], ["--timeout", "0"], ["--timeout"], ["--socket"],
        ["--socket", ""], ["pre-tool", "--unknown", "x"],
    ])
    func badArguments(args: [String]) {
        let config = BridgeConfig.resolve(arguments: args, environment: [:], homeDirectory: home)
        #expect(config.socketPath == BridgeConfig.defaultSocketPath(homeDirectory: home))
        #expect(config.timeoutOverride == nil)
    }

    @Test("Approvals wait long; other events give up fast")
    func defaultTimeouts() {
        let config = BridgeConfig.resolve(arguments: [], environment: [:], homeDirectory: home)
        #expect(config.timeout(for: .permissionRequest) == BridgeConfig.approvalTimeout)
        // Approvals moved to PermissionRequest, so tool calls never wait long on Overnight.
        for kind in [HookEventKind.preToolUse, .sessionStart, .stop, .postToolUse, .notification, .sessionEnd, .other("X")] {
            #expect(config.timeout(for: kind) == BridgeConfig.eventTimeout)
        }
        #expect(BridgeConfig.eventTimeout <= .seconds(2))
    }
}

@Suite("Bridge runner")
struct BridgeRunnerTests {

    private let config = BridgeConfig.resolve(arguments: [], environment: [:], homeDirectory: "/Users/me")

    /// Records what the runner tried to send and answers with a canned outcome.
    final class FakeTransport: @unchecked Sendable {
        var calls: [(payload: String, path: String, timeout: Duration)] = []
        var outcome: BridgeOutcome
        init(_ outcome: BridgeOutcome = .appUnavailable) { self.outcome = outcome }
        func send(_ payload: String, _ path: String, _ timeout: Duration) -> BridgeOutcome {
            calls.append((payload, path, timeout))
            return outcome
        }
    }

    private func run(_ json: String, _ fake: FakeTransport) -> HookOutput {
        BridgeRunner.run(input: Data(json.utf8), config: config, transport: fake.send)
    }

    private func object(_ payload: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any])
    }

    // MARK: - Forwarding

    @Test("A normal payload is forwarded unchanged to the configured socket")
    func forwardsUnchanged() {
        let fake = FakeTransport()
        let json = #"{"session_id":"s1","hook_event_name":"Stop"}"#
        _ = run(json, fake)
        #expect(fake.calls.count == 1)
        #expect(fake.calls.first?.payload == json)
        #expect(fake.calls.first?.path == config.socketPath)
    }

    @Test("PermissionRequest uses the long approval timeout; other events the short one")
    func timeoutsPerEvent() {
        let fake = FakeTransport()
        _ = run(#"{"session_id":"s1","hook_event_name":"PermissionRequest","tool_name":"Bash"}"#, fake)
        _ = run(#"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash"}"#, fake)
        _ = run(#"{"session_id":"s1","hook_event_name":"Stop"}"#, fake)
        #expect(fake.calls.map(\.timeout) == [BridgeConfig.approvalTimeout, BridgeConfig.eventTimeout,
                                              BridgeConfig.eventTimeout])
    }

    @Test("The app's answer becomes Claude Code output")
    func mapsAnswer() throws {
        let fake = FakeTransport(.response(BridgeResponse(id: "r", decision: .deny, reason: "paused")))
        let out = run(#"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Bash"}"#, fake)
        #expect(out.stdout.contains(#""permissionDecision":"deny""#))
        #expect(out.exitCode == 0)
    }

    @Test("App down → silent pass-through")
    func appDown() {
        let out = run(#"{"session_id":"s1","hook_event_name":"PreToolUse"}"#, FakeTransport(.appUnavailable))
        #expect(out == .passThrough)
    }

    // MARK: - Bad input never reaches the app

    @Test("Invalid input passes through without contacting the app", arguments: [
        "", "not json", "[]", #"{"hook_event_name":"Stop"}"#,
    ])
    func invalidInput(json: String) {
        let fake = FakeTransport(.response(BridgeResponse(id: "r", decision: .deny)))
        #expect(run(json, fake) == .passThrough)
        #expect(fake.calls.isEmpty)
    }

    // MARK: - Oversized payloads

    @Test("Huge tool output is dropped; the event still reaches the app")
    func dropsHugeToolResponse() throws {
        let fake = FakeTransport()
        let huge = String(repeating: "x", count: 2_000_000)
        _ = run(#"{"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"cat big.log"},"tool_response":{"stdout":"\#(huge)"}}"#, fake)

        let sent = try object(try #require(fake.calls.first?.payload))
        #expect(sent["tool_response"] == nil)
        #expect(sent["session_id"] as? String == "s1")
        #expect((sent["tool_input"] as? [String: Any])?["command"] as? String == "cat big.log")
        #expect(sent["overnight_truncated"] as? Bool == true)
        #expect(fake.calls[0].payload.utf8.count <= BridgeRunner.maxPayloadBytes)
    }

    @Test("Huge file content in tool_input is dropped, file path kept")
    func shrinksToolInput() throws {
        let fake = FakeTransport()
        let huge = String(repeating: "y", count: 2_000_000)
        _ = run(#"{"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Write","tool_input":{"file_path":"/a.txt","content":"\#(huge)"}}"#, fake)

        let sent = try object(try #require(fake.calls.first?.payload))
        let input = try #require(sent["tool_input"] as? [String: Any])
        #expect(input["file_path"] as? String == "/a.txt")
        #expect(input["content"] == nil)
    }

    @Test("Huge prompts and commands are cut to a safe length")
    func truncatesLongStrings() throws {
        let fake = FakeTransport()
        let huge = String(repeating: "z", count: 2_000_000)
        _ = run(#"{"session_id":"s1","hook_event_name":"UserPromptSubmit","prompt":"\#(huge)"}"#, fake)

        let sent = try object(try #require(fake.calls.first?.payload))
        let prompt = try #require(sent["prompt"] as? String)
        #expect(prompt.count == BridgeRunner.maxStringLength)
    }

    @Test("Small payloads are never rewritten")
    func smallUntouched() {
        let fake = FakeTransport()
        let json = #"{"session_id":"s1","hook_event_name":"PostToolUse","tool_response":{"stdout":"ok"}}"#
        _ = run(json, fake)
        #expect(fake.calls.first?.payload == json)
    }
}
