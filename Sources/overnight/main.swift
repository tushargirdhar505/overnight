// overnight: command-line helper. Today: add/remove the Claude Code hooks.
// All logic lives in OvernightCore (OvernightCLI), where it is unit-tested.

import Foundation
import OvernightCore

let environment = ProcessInfo.processInfo.environment

// Keep the path as invoked (e.g. a Homebrew bin symlink), not the resolved one,
// so upgrades that move the real files don't break the installed hook.
var executable = CommandLine.arguments.first ?? "overnight"
if !executable.hasPrefix("/") {
    executable = executable.contains("/")
        ? (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(executable)
        : (Bundle.main.executablePath ?? executable)   // found via $PATH
}

let result = OvernightCLI.run(arguments: Array(CommandLine.arguments.dropFirst()),
                            environment: environment,
                            homeDirectory: environment["HOME"] ?? NSHomeDirectory(),
                            executablePath: (executable as NSString).standardizingPath)
FileHandle.standardOutput.write(Data(result.stdout.utf8))
FileHandle.standardError.write(Data(result.stderr.utf8))
exit(result.exitCode)
