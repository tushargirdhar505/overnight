import Foundation
import Testing
@testable import OvernightCore
import OvernightTestSupport

@Suite("Helper messages")
struct HelperProtocolTests {

    @Test("Requests round-trip", arguments: [HelperRequest.keepAwake(leaseSeconds: 90), .allowSleep, .status])
    func requestRoundTrip(request: HelperRequest) throws {
        let data = try HelperMessages.encode(request)
        #expect(try HelperMessages.decodeRequest(data) == request)
    }

    @Test("Wire format is small, versioned JSON")
    func wireFormat() throws {
        let json = try #require(JSONSerialization.jsonObject(with: HelperMessages.encode(HelperRequest.keepAwake(leaseSeconds: 90)))
                                as? [String: Any])
        #expect(json["v"] as? Int == 1)
        #expect(json["type"] as? String == "keepAwake")
        #expect(json["lease"] as? Int == 90)
    }

    @Test("Garbage and future versions are rejected",
          arguments: ["", "nope", #"{"v":2,"type":"status"}"#, #"{"v":1,"type":"selfDestruct"}"#, #"{"v":1,"type":"keepAwake"}"#])
    func rejects(raw: String) {
        #expect(throws: (any Error).self) { try HelperMessages.decodeRequest(Data(raw.utf8)) }
    }

    @Test("Replies round-trip")
    func replyRoundTrip() throws {
        let reply = HelperReply(sleepDisabled: true, leaseRemainingSeconds: 42, refused: .tooHot, error: "x")
        #expect(try HelperMessages.decodeReply(HelperMessages.encode(reply)) == reply)
    }
}

@Suite("Helper service")
struct HelperServiceTests {

    private func make() -> (HelperService, FakeSleepControl, FakeWorld) {
        let control = FakeSleepControl()
        let world = FakeWorld()
        let service = HelperService(control: control, now: { world.now }, safety: { world.safety })
        return (service, control, world)
    }

    private func send(_ service: HelperService, _ request: HelperRequest) throws -> HelperReply {
        try HelperMessages.decodeReply(service.handle(HelperMessages.encode(request)))
    }

    @Test("On start it always switches sleep back on (clears a crash's leftovers)")
    func startRestores() {
        let (service, control, _) = make()
        service.start()
        #expect(control.calls == [false])
    }

    @Test("keepAwake disables sleep once; renewals don't call pmset again")
    func keepAwake() throws {
        let (service, control, _) = make()
        service.start()
        let reply = try send(service, .keepAwake(leaseSeconds: 90))
        #expect(reply.sleepDisabled)
        #expect(reply.leaseRemainingSeconds == 90)
        _ = try send(service, .keepAwake(leaseSeconds: 90))
        #expect(control.calls == [false, true])
    }

    @Test("App goes silent → sleep restored when the lease runs out")
    func appGoesSilent() throws {
        let (service, control, world) = make()
        service.start()
        _ = try send(service, .keepAwake(leaseSeconds: 30))
        world.advance(.seconds(29)); service.tick()
        #expect(control.calls == [false, true])
        world.advance(.seconds(1)); service.tick()
        #expect(control.calls == [false, true, false])
        #expect(try send(service, .status).sleepDisabled == false)
    }

    @Test("allowSleep restores sleep at once")
    func allowSleep() throws {
        let (service, control, _) = make()
        service.start()
        _ = try send(service, .keepAwake(leaseSeconds: 90))
        let reply = try send(service, .allowSleep)
        #expect(!reply.sleepDisabled)
        #expect(reply.leaseRemainingSeconds == nil)
        #expect(control.calls == [false, true, false])
    }

    @Test("Refusal is reported and nothing is disabled")
    func refusal() throws {
        let (service, control, world) = make()
        service.start()
        world.safety = HelperSafety(battery: BatteryStatus(percent: 3, onBattery: true), thermal: .nominal)
        let reply = try send(service, .keepAwake(leaseSeconds: 90))
        #expect(reply.refused == .batteryLow)
        #expect(!reply.sleepDisabled)
        #expect(control.calls == [false])
    }

    @Test("Battery collapses mid-lease → next tick restores sleep")
    func batteryMidLease() throws {
        let (service, control, world) = make()
        service.start()
        _ = try send(service, .keepAwake(leaseSeconds: 300))
        world.safety = HelperSafety(battery: BatteryStatus(percent: 5, onBattery: true), thermal: .nominal)
        service.tick()
        #expect(control.calls.last == false)
    }

    @Test("A failed pmset call is retried on the next tick")
    func retries() throws {
        let (service, control, world) = make()
        service.start()
        _ = try send(service, .keepAwake(leaseSeconds: 30))
        control.failNext(1)
        world.advance(.seconds(30)); service.tick()        // restore fails
        #expect(control.calls == [false, true, false])
        service.tick()                                      // retried
        #expect(control.calls == [false, true, false, false])
        service.tick()                                      // now in sync: no more calls
        #expect(control.calls.count == 4)
    }

    @Test("After a failed call the real state is unknown, so it is re-applied even if the wish flips back")
    func unknownAfterFailure() throws {
        let (service, control, _) = make()
        service.start()
        _ = try send(service, .keepAwake(leaseSeconds: 90))
        control.failNext(1)
        _ = try send(service, .allowSleep)                    // fails
        let reply = try send(service, .keepAwake(leaseSeconds: 90))
        #expect(control.calls == [false, true, false, true])  // re-asserted, not assumed
        #expect(reply.sleepDisabled)
    }

    @Test("Status after an expired lease tells the truth, even before the next tick")
    func statusAfterExpiry() throws {
        let (service, control, world) = make()
        service.start()
        _ = try send(service, .keepAwake(leaseSeconds: 30))
        world.advance(.seconds(31))
        let reply = try send(service, .status)
        #expect(!reply.sleepDisabled)
        #expect(reply.leaseRemainingSeconds == nil)
        #expect(control.calls.last == false)
    }

    @Test("A failed disable is reported, not hidden")
    func failedDisable() throws {
        let (service, control, _) = make()
        service.start()
        control.failNext(1)
        let reply = try send(service, .keepAwake(leaseSeconds: 90))
        #expect(!reply.sleepDisabled)
        #expect(reply.error != nil)
    }

    @Test("Bad request → error reply, state unchanged")
    func badRequest() throws {
        let (service, control, _) = make()
        service.start()
        _ = try send(service, .keepAwake(leaseSeconds: 90))
        let reply = try HelperMessages.decodeReply(service.handle(Data("garbage".utf8)))
        #expect(reply.error != nil)
        #expect(reply.sleepDisabled)
        #expect(control.calls == [false, true])
    }

    @Test("Shutdown (helper quitting) restores sleep")
    func shutdown() throws {
        let (service, control, _) = make()
        service.start()
        _ = try send(service, .keepAwake(leaseSeconds: 90))
        service.shutdown()
        #expect(control.calls.last == false)
    }

    @Test("Safe under concurrent calls")
    func concurrent() async throws {
        let (service, _, _) = make()
        service.start()
        let request = try HelperMessages.encode(HelperRequest.keepAwake(leaseSeconds: 90))
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<200 {
                group.addTask { if i % 2 == 0 { _ = service.handle(request) } else { service.tick() } }
            }
        }
        #expect(try send(service, .status).sleepDisabled)
    }
}
