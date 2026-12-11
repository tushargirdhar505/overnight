import Foundation
import Testing
@testable import OvernightSystem

enum FakeRunnerError: Error { case unexpectedCall }

/// Scripted command results, recording every call.
final class FakeRunner: CommandRunner, @unchecked Sendable {
    private let lock = NSLock()
    private var script: [Result<CommandResult, Error>]
    private(set) var calls: [[String]] = []
    init(_ script: [Result<CommandResult, Error>]) { self.script = script }
    func run(_ path: String, _ arguments: [String], timeout: Duration) throws -> CommandResult {
        try lock.withLock {
            calls.append([path] + arguments)
            guard !script.isEmpty else { throw FakeRunnerError.unexpectedCall }
            return try script.removeFirst().get()
        }
    }
}

@Suite("pmset sleep control")
struct PmsetSleepControlTests {

    private func ok(_ out: String = "") -> Result<CommandResult, Error> { .success(CommandResult(status: 0, stdout: out, stderr: "")) }
    private func settings(_ value: Int) -> Result<CommandResult, Error> {
        ok("System-wide power settings:\n SleepDisabled\t\t\(value)\nCurrently in use:\n sleep 1\n")
    }

    @Test("Runs pmset, then reads the setting back", arguments: [true, false])
    func setsAndVerifies(disabled: Bool) throws {
        let runner = FakeRunner([ok(), settings(disabled ? 1 : 0)])
        try PmsetSleepControl(runner: runner).setSleepDisabled(disabled)
        #expect(runner.calls == [
            ["/usr/bin/pmset", "-a", "disablesleep", disabled ? "1" : "0"],
            ["/usr/bin/pmset", "-g"],
        ])
    }

    @Test("pmset failing (e.g. not root) is an error, with its message")
    func commandFails() {
        let runner = FakeRunner([.success(CommandResult(status: 1, stdout: "", stderr: "must be run as root"))])
        #expect(throws: PmsetError.commandFailed(status: 1, message: "must be run as root")) {
            try PmsetSleepControl(runner: runner).setSleepDisabled(true)
        }
        #expect(runner.calls.count == 1, "no read-back after a failure")
    }

    @Test("pmset's 'must be run as root' is a failure even though it exits 0 (real pmset behaviour)")
    func rootMessageWithExitZero() {
        let runner = FakeRunner([ok("'pmset' must be run as root...\n")])
        #expect(throws: PmsetError.commandFailed(status: 0, message: "'pmset' must be run as root...")) {
            try PmsetSleepControl(runner: runner).setSleepDisabled(true)
        }
    }

    @Test("Exit 0 but the setting didn't change is an error")
    func notApplied() {
        let runner = FakeRunner([ok(), settings(0)])
        #expect(throws: PmsetError.notApplied) { try PmsetSleepControl(runner: runner).setSleepDisabled(true) }
    }

    @Test("Unreadable read-back is an error, never assumed fine")
    func unreadable() {
        let runner = FakeRunner([ok(), ok("garbage")])
        #expect(throws: PmsetError.notApplied) { try PmsetSleepControl(runner: runner).setSleepDisabled(true) }
    }

    @Test("A runner error (timeout, missing binary) is passed on")
    func runnerError() {
        let runner = FakeRunner([.failure(CommandError.timedOut)])
        #expect(throws: CommandError.timedOut) { try PmsetSleepControl(runner: runner).setSleepDisabled(false) }
    }

    @Test("Reads the current state")
    func current() throws {
        #expect(try PmsetSleepControl(runner: FakeRunner([settings(1)])).isSleepDisabled() == true)
        #expect(throws: PmsetError.notApplied) { try PmsetSleepControl(runner: FakeRunner([ok("x")])).isSleepDisabled() }
    }
}

@Suite("Command runner (real processes)")
struct ProcessRunnerTests {

    @Test("Captures exit status, stdout and stderr")
    func captures() throws {
        let r = try ProcessRunner().run("/bin/sh", ["-c", "echo out; echo err >&2; exit 3"], timeout: .seconds(5))
        #expect(r == CommandResult(status: 3, stdout: "out\n", stderr: "err\n"))
    }

    @Test("A hung command is killed at the timeout")
    func timeout() {
        let start = ContinuousClock.now
        #expect(throws: CommandError.timedOut) {
            try ProcessRunner().run("/bin/sleep", ["10"], timeout: .milliseconds(300))
        }
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    @Test("A missing program is an error")
    func missing() {
        #expect(throws: (any Error).self) { try ProcessRunner().run("/nope/pmset", [], timeout: .seconds(1)) }
    }

    @Test("Large output doesn't deadlock")
    func largeOutput() throws {
        let r = try ProcessRunner().run("/bin/sh", ["-c", "yes x | head -c 1000000"], timeout: .seconds(10))
        #expect(r.stdout.count == 1_000_000)
    }
}

@Suite("Integration: real pmset (read-only, never changes your settings)")
struct RealPmsetTests {

    @Test("Reads this Mac's real SleepDisabled value")
    func readsReal() throws {
        _ = try PmsetSleepControl(runner: ProcessRunner()).isSleepDisabled()
    }

    @Test("Without root, setting fails loudly and nothing changes", .enabled(if: getuid() != 0))
    func notRoot() throws {
        let control = PmsetSleepControl(runner: ProcessRunner())
        let before = try control.isSleepDisabled()
        // Only runs when not root, so pmset refuses and nothing can change.
        #expect {
            try control.setSleepDisabled(!before)
        } throws: { error in
            guard case PmsetError.commandFailed(_, let message) = error else { return false }
            return message.contains("root")
        }
        #expect(try control.isSleepDisabled() == before)
    }
}
