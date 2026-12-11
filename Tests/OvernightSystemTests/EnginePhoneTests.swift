import Foundation
import Testing
import OvernightCore
import OvernightTestSupport
@testable import OvernightSystem

/// The engine together with a real PhoneLink over a fake bot.
@Suite("App engine with a phone")
struct EnginePhoneTests {
    static let me: Int64 = 42

    final class Rig: @unchecked Sendable {
        let helper = FakeMessenger()
        let bot = FakeBot()
        let readings = Locked(Readings(battery: BatteryStatus(percent: 80, onBattery: false),
                                       thermal: .nominal, lidClosed: true, online: true))
        let phone: PhoneLink
        let engine: AppEngine

        init(paired: Bool = true, withPhone: Bool = true) {
            let world = helper.world, readings = self.readings
            phone = PhoneLink(bot: bot, chatID: paired ? EnginePhoneTests.me : nil, now: { world.now },
                              statusText: { "" }, setPaused: { _ in }, onPairingChange: { _ in })
            engine = AppEngine(helper: helper, phone: withPhone ? phone : nil,
                               now: { world.now }, read: { readings.get() })
        }

        func away(_ value: Bool) {
            readings.update { $0.lidClosed = value; $0.idleSeconds = 0; $0.screenLocked = false }
        }

        func request(_ name: String, session: String = "s1", id: String = "r1", extra: String = "") -> BridgeRequest {
            BridgeRequest(id: id, payload: #"{"session_id":"\#(session)","hook_event_name":"\#(name)","cwd":"/Users/me/app"\#(extra)"#
                          + "}")
        }

        func permission(tool: String = "Bash", id: String = "r1") -> BridgeRequest {
            request("PermissionRequest", id: id, extra: #","tool_name":"\#(tool)","tool_input":{"command":"npm install"}"#)
        }

        /// Sends a permission request and waits until the phone message is out.
        func startPermission() async throws -> Task<BridgeResponse, Never> {
            let engine = self.engine, req = permission()
            let task = Task { await engine.handle(req) }
            for _ in 0..<200 where bot.sent.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
            try #require(bot.sent.count == 1)
            return task
        }

        /// The engine's answer to a request, or nil if it didn't answer within 5 s.
        func decide(_ request: BridgeRequest) async -> BridgeDecision? {
            let engine = self.engine
            return await within { await engine.handle(request) }?.decision
        }

        func tap(_ answer: ApprovalAnswer) async {
            let token = String(bot.sent.last?.buttons?.first?.first?.data.dropFirst(2) ?? "")
            await phone.process([TelegramUpdate(updateID: 1, content: .callback(TelegramCallback(
                id: "cb", fromID: EnginePhoneTests.me, chatID: EnginePhoneTests.me, messageID: 1001,
                data: PhoneCommand.buttonData(token: token, answer: answer))))])
        }
    }

    @Test("Away from the Mac, a permission request waits for the phone and returns the tap",
          arguments: [(ApprovalAnswer.allow, BridgeDecision.allow), (.deny, .deny)])
    func phoneDecides(answer: ApprovalAnswer, decision: BridgeDecision) async throws {
        let rig = Rig()
        let task = try await rig.startPermission()
        await rig.tap(answer)
        let response = try #require(await task.value(within: .seconds(5)))
        #expect(response.id == "r1")
        #expect(response.decision == decision)
        if decision == .deny { #expect(response.reason?.contains("phone") == true) }
    }

    @Test("While waiting for the phone, the Mac stays awake")
    func awakeWhileWaiting() async throws {
        let rig = Rig()
        let task = try await rig.startPermission()
        #expect(await rig.engine.snapshot.decision == .stayAwake)
        await rig.tap(.allow)
        #expect(await task.value(within: .seconds(5)) != nil)
    }

    @Test("Other hooks keep flowing while one waits for the phone")
    func noBlocking() async throws {
        let rig = Rig()
        let task = try await rig.startPermission()
        let other = await rig.engine.handle(rig.request("PostToolUse", session: "s2", id: "r2"))
        #expect(other.decision == BridgeDecision.none)
        await rig.tap(.allow)
        #expect(await task.value(within: .seconds(5)) != nil)
    }

    @Test("At the Mac, nothing goes to the phone: the normal dialog shows at once")
    func atMac() async {
        let rig = Rig()
        rig.away(false)
        #expect(await rig.decide(rig.permission()) == BridgeDecision.none)
        #expect(rig.bot.sent.isEmpty)
    }

    @Test("Screen locked or idle counts as away")
    func lockedOrIdle() async throws {
        let rig = Rig()
        rig.away(false)
        rig.readings.update { $0.screenLocked = true }
        let task = try await rig.startPermission()
        await rig.tap(.allow)
        #expect(await task.value(within: .seconds(5))?.decision == .allow)

        let idle = Rig()
        idle.away(false)
        idle.readings.update { $0.idleSeconds = ApprovalRoute.awayAfterIdleSeconds }
        let t2 = try await idle.startPermission()
        await idle.tap(.deny)
        #expect(await t2.value(within: .seconds(5))?.decision == .deny)
    }

    @Test("The idle time from Settings decides when approvals go to the phone")
    func idleFromSettings() async throws {
        let rig = Rig()
        var s = OvernightSettings(); s.phoneAfterIdleMinutes = 5
        await rig.engine.apply(s)
        rig.away(false)
        rig.readings.update { $0.idleSeconds = 200 }
        #expect(await rig.decide(rig.permission()) == BridgeDecision.none)
        #expect(rig.bot.sent.isEmpty)
        rig.readings.update { $0.idleSeconds = 300 }
        let task = try await rig.startPermission()
        await rig.tap(.allow)
        #expect(await task.value(within: .seconds(5))?.decision == .allow)
    }

    @Test("Phone approvals switched off, no phone, or not paired: the Mac decides")
    func off() async {
        let rig = Rig()
        await rig.engine.setPhoneApprovals(false)
        #expect(await rig.decide(rig.permission()) == BridgeDecision.none)
        #expect(await Rig(paired: false).decide(rig.permission()) == BridgeDecision.none)
        #expect(await Rig(withPhone: false).decide(rig.permission()) == BridgeDecision.none)
        #expect(rig.bot.sent.isEmpty)
    }

    @Test("Questions and plan reviews stay on the Mac")
    func questions() async {
        let rig = Rig()
        #expect(await rig.decide(rig.permission(tool: "AskUserQuestion")) == BridgeDecision.none)
        #expect(rig.bot.sent.isEmpty)
    }

    @Test("Only PermissionRequest asks the phone; tool calls are never decided")
    func onlyPermissionRequests() async {
        let rig = Rig()
        let response = await rig.engine.handle(rig.request("PreToolUse", extra: #","tool_name":"Bash""#))
        #expect(response.decision == BridgeDecision.none)
        #expect(rig.bot.sent.isEmpty)
    }

    @Test("When Claude finishes while you're away, the phone hears about it")
    func finishedAway() async {
        let rig = Rig()
        _ = await rig.engine.handle(rig.request("UserPromptSubmit"))
        _ = await rig.engine.handle(rig.request("Stop", extra: #","last_assistant_message":"All tests pass.""#))
        #expect(rig.bot.sent.map(\.text) == ["✅ app finished\n\nAll tests pass."])
    }

    @Test("A turn that leaves background work running is not 'finished', and the Mac stays awake")
    func backgroundNotFinished() async {
        let rig = Rig()
        _ = await rig.engine.handle(rig.request("UserPromptSubmit"))
        _ = await rig.engine.handle(rig.request("Stop", extra: #","last_assistant_message":"Waiting for sleep.","background_tasks":[{"id":"t","type":"shell","status":"running"}]"#))
        #expect(rig.bot.sent.isEmpty)
        #expect(await rig.engine.snapshot.decision == .stayAwake)
    }

    @Test("Phone answers are counted in the away report")
    func approvalsInReport() async throws {
        let rig = Rig()
        _ = await rig.engine.tick()
        let task = try await rig.startPermission()
        await rig.tap(.allow)
        _ = await task.value(within: .seconds(5))
        rig.helper.world.advance(.seconds(31 * 60))
        rig.away(false)
        _ = await rig.engine.tick()
        let report = try #require(await rig.engine.snapshot.awayReport)
        #expect(report.approvals == AwayReport.Approvals(allowed: 1))
    }

    @Test("At the Mac, finishing sends nothing")
    func finishedAtMac() async {
        let rig = Rig()
        rig.away(false)
        _ = await rig.engine.handle(rig.request("Stop", extra: #","last_assistant_message":"x""#))
        #expect(rig.bot.sent.isEmpty)
    }

    @Test("Ending a session hands its waiting approval back to the Mac")
    func sessionEnd() async throws {
        let rig = Rig()
        let task = try await rig.startPermission()
        _ = await rig.engine.handle(rig.request("SessionEnd", id: "r9"))
        #expect(await task.value(within: .seconds(5))?.decision == BridgeDecision.none)
    }

    @Test("The engine's timer expires approvals nobody answered")
    func timerExpires() async throws {
        let rig = Rig()
        let task = try await rig.startPermission()
        rig.helper.world.advance(ApprovalDesk.phoneTimeout)
        _ = await rig.engine.tick()
        #expect(await task.value(within: .seconds(5))?.decision == BridgeDecision.none)
    }

    @Test("Quitting hands waiting approvals back to the Mac")
    func quit() async throws {
        let rig = Rig()
        let task = try await rig.startPermission()
        await rig.engine.shutdown()
        #expect(await task.value(within: .seconds(5))?.decision == BridgeDecision.none)
    }
}
