import Foundation
import Testing
@testable import OvernightCore

@Suite("Agent kinds")
struct AgentKindTests {
    private func parse(_ json: String) -> HookEvent { try! HookEvent.parse(Data(json.utf8)) }

    @Test("Events are Claude unless the bridge tagged them as Codex")
    func kind() {
        #expect(parse(#"{"session_id":"s","hook_event_name":"Stop"}"#).agent == .claude)
        #expect(parse(#"{"session_id":"s","hook_event_name":"Stop","overnight_agent":"codex"}"#).agent == .codex)
        #expect(parse(#"{"session_id":"s","hook_event_name":"Stop","overnight_agent":"zzz"}"#).agent == .claude)
    }

    @Test("Labels name Codex but keep Claude's as before")
    func labels() {
        #expect(AgentKind.claude.label(cwd: "/Users/me/app") == "app")
        #expect(AgentKind.codex.label(cwd: "/Users/me/app") == "Codex · app")
        #expect(AgentKind.claude.label(cwd: nil) == nil)
        #expect(AgentKind.codex.label(cwd: nil) == "Codex")
    }

    @Test("Bridge flag --agent picks the agent; anything else means Claude")
    func bridgeFlag() {
        func agent(_ args: [String]) -> AgentKind {
            BridgeConfig.resolve(arguments: args, environment: [:], homeDirectory: "/h").agent
        }
        #expect(agent([]) == .claude)
        #expect(agent(["--agent", "codex"]) == .codex)
        #expect(agent(["--agent", "nope"]) == .claude)
        #expect(agent(["--agent"]) == .claude)
    }

    @Test("The bridge tags Codex payloads and leaves Claude's byte-for-byte")
    func tagging() throws {
        let input = Data(#"{"session_id":"s","hook_event_name":"Stop"}"#.utf8)
        var sent: [String] = []
        let transport: BridgeRunner.Transport = { payload, _, _ in sent.append(payload); return .appUnavailable }
        let claude = BridgeConfig.resolve(arguments: [], environment: [:], homeDirectory: "/h")
        let codex = BridgeConfig.resolve(arguments: ["--agent", "codex"], environment: [:], homeDirectory: "/h")
        _ = BridgeRunner.run(input: input, config: claude, transport: transport)
        _ = BridgeRunner.run(input: input, config: codex, transport: transport)
        #expect(sent[0] == String(data: input, encoding: .utf8))
        #expect(try HookEvent.parse(Data(sent[1].utf8)).agent == .codex)
        #expect(try HookEvent.parse(Data(sent[1].utf8)).sessionID == "s")
    }

    @Test("Sessions remember their agent; watchdog and approval texts name Codex")
    func flows() {
        let t = ContinuousClock.now
        let prompt = parse(#"{"session_id":"c1","hook_event_name":"UserPromptSubmit","cwd":"/a/app","overnight_agent":"codex"}"#)
        var tracker = SessionTracker()
        tracker.record(prompt, at: t)
        #expect(tracker.sessions["c1"]?.agent == .codex)

        var stuck = StuckDetector(stallAfter: .seconds(60), loopThreshold: 5)
        _ = stuck.record(prompt, at: t)
        let alerts = stuck.check(sessions: Array(tracker.sessions.values), at: t.advanced(by: .seconds(60)))
        #expect(alerts == [.stalled(sessionID: "c1", folder: "Codex · app", minutes: 1, lastCommand: nil)])

        var loop = StuckDetector(stallAfter: .seconds(60), loopThreshold: 1)
        let bash = parse(#"{"session_id":"c1","hook_event_name":"PreToolUse","cwd":"/a/app","tool_name":"Bash","tool_input":{"command":"ls"},"overnight_agent":"codex"}"#)
        #expect(loop.record(bash, at: t) == .looping(sessionID: "c1", folder: "Codex · app", command: "ls", times: 1))

        var desk = ApprovalDesk()
        let ask = parse(#"{"session_id":"c1","hook_event_name":"PermissionRequest","cwd":"/a/app","tool_name":"Bash","tool_input":{"command":"ls"},"overnight_agent":"codex"}"#)
        #expect(desk.open(ask, requestID: "r", at: t)?.folder == "Codex · app")

        var journal = AwayJournal(minimumAway: .seconds(1))
        _ = journal.update(away: true, at: t)
        journal.record(bash, at: t)
        #expect(journal.update(away: false, at: t.advanced(by: .seconds(5)))?.sessions.first?.folder == "Codex · app")
    }
}
