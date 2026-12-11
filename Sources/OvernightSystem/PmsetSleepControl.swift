import Foundation
import OvernightCore

public enum PmsetError: Error, Equatable, Sendable {
    /// pmset exited non-zero (most often: not running as root).
    case commandFailed(status: Int32, message: String)
    /// pmset said OK, but reading the setting back doesn't show the change (or can't be read).
    case notApplied
}

/// The real `SleepControl`: `pmset -a disablesleep 0|1`, then reads it back to be sure.
/// Needs root to change anything; reading works for anyone.
public struct PmsetSleepControl: SleepControl {
    private let runner: CommandRunner
    private let timeout: Duration

    public init(runner: CommandRunner = ProcessRunner(), timeout: Duration = .seconds(10)) {
        self.runner = runner
        self.timeout = timeout
    }

    public func setSleepDisabled(_ disabled: Bool) throws {
        let result = try runner.run(Pmset.path, Pmset.arguments(sleepDisabled: disabled), timeout: timeout)
        // pmset prints "'pmset' must be run as root..." to stdout and still exits 0.
        let message = (result.stderr + result.stdout).trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.status == 0, !message.contains("must be run as root") else {
            throw PmsetError.commandFailed(status: result.status, message: message)
        }
        guard try isSleepDisabled() == disabled else { throw PmsetError.notApplied }
    }

    public func isSleepDisabled() throws -> Bool {
        let result = try runner.run(Pmset.path, ["-g"], timeout: timeout)
        guard result.status == 0, let value = Pmset.sleepDisabled(fromSettingsOutput: result.stdout) else {
            throw PmsetError.notApplied
        }
        return value
    }
}
