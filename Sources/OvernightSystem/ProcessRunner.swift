import Foundation

public struct CommandResult: Equatable, Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String

    public init(status: Int32, stdout: String, stderr: String) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum CommandError: Error, Equatable, Sendable {
    case timedOut
}

/// Runs a program and waits for it. A protocol so tests can script the results.
public protocol CommandRunner: Sendable {
    func run(_ path: String, _ arguments: [String], timeout: Duration) throws -> CommandResult
}

/// Real runner. Blocking: call it from a thread or queue of its own, never the async pool.
public struct ProcessRunner: CommandRunner {
    public init() {}

    public func run(_ path: String, _ arguments: [String], timeout: Duration) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err

        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        try process.run()

        // Drain both pipes while it runs, or a chatty program fills the pipe and stalls.
        let output = Drain(out.fileHandleForReading)
        let errors = Drain(err.fileHandleForReading)

        let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
        if exited.wait(timeout: .now() + seconds) == .timedOut {
            process.terminate()
            if exited.wait(timeout: .now() + 1) == .timedOut { kill(process.processIdentifier, SIGKILL) }
            throw CommandError.timedOut
        }
        return CommandResult(status: process.terminationStatus, stdout: output.finish(), stderr: errors.finish())
    }

    /// Reads a pipe to the end on its own thread.
    private final class Drain: @unchecked Sendable {
        private var data = Data()
        private let done = DispatchSemaphore(value: 0)
        init(_ handle: FileHandle) {
            Thread.detachNewThread { [self] in
                data = handle.readDataToEndOfFile()
                done.signal()
            }
        }
        func finish() -> String {
            done.wait()
            return String(decoding: data, as: UTF8.self)
        }
    }
}
