import Foundation
import Testing
@testable import LidlessCore

/// Payload shapes mirror what Claude Code actually sent to ~/hook-spy.sh.
@Suite("HookEvent parsing")
struct HookEventTests {

    private func parse(_ json: String) throws -> HookEvent {
        try HookEvent.parse(Data(json.utf8))
    }

    // MARK: - Known events

    @Test("PreToolUse for Bash exposes tool name and command")
    func preToolUseBash() throws {
        let e = try parse("""
        {"session_id":"1a1bfcc2-778a","cwd":"/Users/me/app","permission_mode":"auto",
         "hook_event_name":"PreToolUse","tool_name":"Bash",
         "tool_input":{"command":"npm test","description":"Run tests"},
         "tool_use_id":"toolu_01"}
        """)
        #expect(e.kind == .preToolUse)
        #expect(e.sessionID == "1a1bfcc2-778a")
        #expect(e.cwd == "/Users/me/app")
        #expect(e.permissionMode == "auto")
        #expect(e.toolName == "Bash")
        #expect(e.command == "npm test")
        #expect(e.filePath == nil)
    }

    @Test("PostToolUse exposes duration")
    func postToolUseDuration() throws {
        let e = try parse("""
        {"session_id":"s1","hook_event_name":"PostToolUse","tool_name":"Bash",
         "tool_input":{"command":"ls"},"tool_response":{"stdout":"a"},"duration_ms":42}
        """)
        #expect(e.kind == .postToolUse)
        #expect(e.durationMs == 42)
    }

    @Test("Edit tool exposes file path and no command")
    func editToolFilePath() throws {
        let e = try parse("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Edit",
         "tool_input":{"file_path":"/tmp/a.swift","old_string":"x","new_string":"y"}}
        """)
        #expect(e.toolName == "Edit")
        #expect(e.filePath == "/tmp/a.swift")
        #expect(e.command == nil)
    }

    @Test("SessionStart exposes source")
    func sessionStart() throws {
        let e = try parse(#"{"session_id":"s1","hook_event_name":"SessionStart","source":"startup"}"#)
        #expect(e.kind == .sessionStart)
        #expect(e.source == "startup")
    }

    @Test("SessionEnd exposes reason")
    func sessionEnd() throws {
        let e = try parse(#"{"session_id":"s1","hook_event_name":"SessionEnd","reason":"logout"}"#)
        #expect(e.kind == .sessionEnd)
        #expect(e.reason == "logout")
    }

    @Test("Simple lifecycle events map to their kinds", arguments: [
        ("Stop", HookEventKind.stop),
        ("UserPromptSubmit", .userPromptSubmit),
        ("Notification", .notification),
    ])
    func simpleKinds(name: String, expected: HookEventKind) throws {
        let e = try parse(#"{"session_id":"s1","hook_event_name":"\#(name)"}"#)
        #expect(e.kind == expected)
    }

    // MARK: - Forward compatibility

    @Test("Unknown future events are kept, not rejected")
    func unknownEvent() throws {
        let e = try parse(#"{"session_id":"s1","hook_event_name":"FutureEvent"}"#)
        #expect(e.kind == .other("FutureEvent"))
    }

    @Test("Unexpected field types do not break parsing")
    func oddFieldTypes() throws {
        let e = try parse("""
        {"session_id":"s1","hook_event_name":"PreToolUse","tool_name":"Weird",
         "tool_input":{"command":123},"duration_ms":"fast","extra":{"nested":[1,2]}}
        """)
        #expect(e.kind == .preToolUse)
        #expect(e.command == nil)
        #expect(e.durationMs == nil)
    }

    @Test("tool_input that is not an object is tolerated")
    func toolInputNotObject() throws {
        let e = try parse(#"{"session_id":"s1","hook_event_name":"PreToolUse","tool_input":"raw"}"#)
        #expect(e.command == nil)
    }

    // MARK: - Errors

    @Test("Invalid JSON throws invalidJSON")
    func invalidJSON() {
        #expect(throws: HookEventParseError.invalidJSON) { try parse("not json") }
    }

    @Test("A JSON array (not an object) throws invalidJSON")
    func notAnObject() {
        #expect(throws: HookEventParseError.invalidJSON) { try parse("[1,2,3]") }
    }

    @Test("Missing session_id throws")
    func missingSession() {
        #expect(throws: HookEventParseError.missingField("session_id")) {
            try parse(#"{"hook_event_name":"Stop"}"#)
        }
    }

    @Test("Missing hook_event_name throws")
    func missingEventName() {
        #expect(throws: HookEventParseError.missingField("hook_event_name")) {
            try parse(#"{"session_id":"s1"}"#)
        }
    }

    @Test("Empty session_id is treated as missing")
    func emptySession() {
        #expect(throws: HookEventParseError.missingField("session_id")) {
            try parse(#"{"session_id":"","hook_event_name":"Stop"}"#)
        }
    }
}
