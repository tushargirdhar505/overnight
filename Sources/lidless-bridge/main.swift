// lidless-bridge: the hook Claude Code runs on every event.
//
//   stdin  ← hook JSON from the agent
//   stdout → decision JSON (PreToolUse only), or nothing
//   exit   → always 0: a broken or missing Lidless app must never break the agent
//
// All logic lives in LidlessCore (BridgeRunner), where it is unit-tested.

import Foundation
import LidlessCore

let environment = ProcessInfo.processInfo.environment
let config = BridgeConfig.resolve(
    arguments: Array(CommandLine.arguments.dropFirst()),
    environment: environment,
    homeDirectory: environment["HOME"] ?? NSHomeDirectory()
)

let input = FileHandle.standardInput.readDataToEndOfFile()
let output = BridgeRunner.run(input: input, config: config, transport: BridgeClient.send(payload:to:timeout:))

if !output.stdout.isEmpty {
    print(output.stdout)
}
exit(output.exitCode)
