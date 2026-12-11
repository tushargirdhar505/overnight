import Foundation
import Testing
import OvernightCore
@testable import OvernightSystem

@Suite("Menu text")
struct MenuTextTests {

    private let t0 = ContinuousClock.now
    private let ac = Readings(battery: BatteryStatus(percent: 37, onBattery: false), thermal: .nominal, lidClosed: false, online: true)

    private func snap(_ decision: PolicyDecision, helper: HelperLink = .ok(sleepDisabled: true),
                      sessions: [TrackedSession] = [], readings: Readings? = nil, paused: Bool = false,
                      offlineFor: Duration = .zero) -> EngineSnapshot {
        EngineSnapshot(decision: decision, sessions: sessions, readings: readings ?? ac, helper: helper,
                       paused: paused, settings: PolicySettings(), offlineFor: offlineFor)
    }

    private func session(_ id: String, _ state: SessionState, cwd: String? = "/Users/me/code/shop", tool: String? = nil, tools: Int = 0) -> TrackedSession {
        TrackedSession(id: id, state: state, cwd: cwd, startedAt: t0, lastSeen: t0, toolUseCount: tools, lastToolName: tool)
    }

    // MARK: Headline

    @Test("Awake and confirmed by the helper")
    func awake() {
        let s = snap(.stayAwake, sessions: [session("a", .working), session("b", .waitingForUser)])
        #expect(MenuText.headline(s) == "Keeping your Mac awake · 2 agents active")
        #expect(MenuText.icon(s) == .awake)
    }

    @Test("One agent: singular")
    func singular() {
        #expect(MenuText.headline(snap(.stayAwake, sessions: [session("a", .working)])) == "Keeping your Mac awake · 1 agent active")
    }

    @Test("Wants awake but the helper can't be reached: say so plainly, warning icon")
    func unreachable() {
        let s = snap(.stayAwake, helper: .unreachable, sessions: [session("a", .working)])
        #expect(MenuText.headline(s) == "Can't reach the Overnight helper · your Mac may sleep")
        #expect(MenuText.icon(s) == .warning)
    }

    @Test("Helper refused", arguments: [(RefusalReason.batteryLow, "battery too low"), (.tooHot, "Mac too hot")])
    func refused(reason: RefusalReason, text: String) {
        let s = snap(.stayAwake, helper: .refused(reason))
        #expect(MenuText.headline(s) == "Helper refused (\(text)) · your Mac may sleep")
        #expect(MenuText.icon(s) == .warning)
    }

    @Test("Wants awake, not confirmed yet")
    func starting() {
        #expect(MenuText.headline(snap(.stayAwake, helper: .unknown)) == "Starting…")
        #expect(MenuText.headline(snap(.stayAwake, helper: .ok(sleepDisabled: false))) == "Starting…")
    }

    @Test("Sleep allowed, with the reason", arguments: [
        (SleepReason.idle, "Your Mac sleeps normally · no agents working"),
        (.batteryLow, "Your Mac sleeps normally · battery at 37%"),
        (.tooHot, "Your Mac sleeps normally · Mac is too hot"),
        (.lidClosedOnBattery, "Your Mac sleeps normally · lid closed on battery"),
        (.paused, "Paused · your Mac sleeps normally"),
    ])
    func sleeping(reason: SleepReason, text: String) {
        let s = snap(.allowSleep(reason), helper: .ok(sleepDisabled: false))
        #expect(MenuText.headline(s) == text)
        #expect(MenuText.icon(s) == (reason == .paused ? .paused : .asleep))
    }

    @Test("Offline shows for how long")
    func offline() {
        #expect(MenuText.headline(snap(.allowSleep(.offline), offlineFor: .seconds(400)))
                == "Your Mac sleeps normally · offline for 6 min")
    }

    // MARK: Lines

    @Test("Session lines: folder, state, last tool, count")
    func sessionLines() {
        #expect(MenuText.sessionLine(session("a", .working, tool: "Bash", tools: 12)) == "shop · working · Bash · 12 tools")
        #expect(MenuText.sessionLine(session("a", .working, tools: 1)) == "shop · working · 1 tool")
        #expect(MenuText.sessionLine(session("a", .waitingForUser)) == "shop · waiting for you")
        #expect(MenuText.sessionLine(session("a", .idle)) == "shop · idle")
        #expect(MenuText.sessionLine(session("abcdef123456", .idle, cwd: nil)) == "session abcdef12 · idle")
    }

    @Test("Power line", arguments: [
        (BatteryStatus?.some(BatteryStatus(percent: 37, onBattery: false)), ThermalLevel.nominal, "Battery 37% · charger · heat normal"),
        (BatteryStatus(percent: 80, onBattery: true), .serious, "Battery 80% · on battery · heat high"),
        (nil, .fair, "No battery · heat warm"),
        (nil, .critical, "No battery · heat critical"),
    ])
    func powerLine(battery: BatteryStatus?, thermal: ThermalLevel, text: String) {
        #expect(MenuText.powerLine(Readings(battery: battery, thermal: thermal, lidClosed: false, online: true)) == text)
    }

    @Test("Helper line", arguments: [
        (HelperLink.unknown, "Helper: checking…"),
        (.ok(sleepDisabled: true), "Helper: sleep off"),
        (.ok(sleepDisabled: false), "Helper: sleep normal"),
        (.refused(.tooHot), "Helper: refused (Mac too hot)"),
        (.unreachable, "Helper: not reachable"),
    ])
    func helperLine(link: HelperLink, text: String) {
        #expect(MenuText.helperLine(link) == text)
    }
}

@Suite("Background work in the menu")
struct BackgroundMenuTextTests {
    @Test("A session with background work says so")
    func backgroundLine() {
        let t = ContinuousClock.now
        let session = TrackedSession(id: "s", state: .backgroundWork, cwd: "/Users/me/app", startedAt: t,
                                     lastSeen: t, toolUseCount: 3, lastToolName: "Bash")
        #expect(MenuText.sessionLine(session) == "app · running in the background")
    }
}

@Suite("Phone status text")
struct PhoneStatusTextTests {
    @Test("/status shows the headline, each agent and power")
    func status() throws {
        let readings = Readings(battery: BatteryStatus(percent: 37, onBattery: false), thermal: .nominal,
                                lidClosed: false, online: true)
        let snapshot = EngineSnapshot(decision: .allowSleep(.idle), sessions: [], readings: readings,
                                      helper: .ok(sleepDisabled: false), paused: false,
                                      settings: PolicySettings(), offlineFor: .zero)
        let text = MenuText.phoneStatus(snapshot)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        #expect(lines.first == MenuText.headline(snapshot))
        #expect(text.contains("No agents running"))
        #expect(lines.last == MenuText.powerLine(readings))
    }
}

@Suite("Menu text: Codex")
struct MenuTextCodexTests {
    @Test("Codex sessions are named in the menu")
    func codexLine() throws {
        var tracker = SessionTracker()
        let event = try HookEvent.parse(Data(#"{"session_id":"c1","hook_event_name":"UserPromptSubmit","cwd":"/a/app","overnight_agent":"codex"}"#.utf8))
        tracker.record(event, at: .now)
        let session = try #require(tracker.sessions["c1"])
        #expect(MenuText.sessionLine(session) == "Codex · app · working")
    }
}
