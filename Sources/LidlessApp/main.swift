// The Lidless app (Contents/MacOS/Lidless in Lidless.app).
// Opened normally: the menu bar app. With a command (Lidless helper status, keep-awake …):
// runs that command in the terminal and exits.

import Foundation
import LidlessCore
import LidlessSystem

let arguments = Array(CommandLine.arguments.dropFirst())

if AppCommands.isCommand(arguments) {
    // Only trust a helper signed by the same team as this app (identifier-only for unsigned
    // dev builds, which the helper rejects anyway).
    let team = CodeSigningIdentity.current()?.teamID
    let helperRequirement = (try? CodeRequirement.make(identifier: HelperIdentity.helperIdentifier, teamID: team))
        ?? #"identifier "dev.lidless.helper""#

    let commands = AppCommands(
        installer: SMAppServiceInstaller(),
        helper: HelperXPCClient(serverRequirement: helperRequirement),
        sleep: { try? await Task.sleep(for: $0) },
        now: { .now },
        print: { line in FileHandle.standardOutput.write(Data((line + "\n").utf8)) })
    Task { exit(await commands.run(arguments)) }
    dispatchMain()
} else {
    LidlessMenuBarApp.main()
}
