// The Overnight app (Contents/MacOS/Overnight in Overnight.app).
// Opened normally: the menu bar app. With a command (Overnight helper status, keep-awake …):
// runs that command in the terminal and exits.

import Foundation
import OvernightCore
import OvernightSystem

let arguments = Array(CommandLine.arguments.dropFirst())

if AppCommands.isCommand(arguments) {
    // Only trust a helper signed by the same team as this app (by app ID for the free,
    // ad-hoc signed download, which has no team).
    let team = CodeSigningIdentity.current()?.teamID
    let helperRequirement = (try? CodeRequirement.make(identifier: HelperIdentity.helperIdentifier, teamID: team))
        ?? #"identifier "tech.tushargirdhar.overnight.helper""#

    let commands = AppCommands(
        installer: HelperInstallers.make(teamID: team, bundlePath: Bundle.main.bundlePath),
        helper: HelperXPCClient(serverRequirement: helperRequirement),
        sleep: { try? await Task.sleep(for: $0) },
        now: { .now },
        print: { line in FileHandle.standardOutput.write(Data((line + "\n").utf8)) })
    Task { exit(await commands.run(arguments)) }
    dispatchMain()
} else {
    OvernightMenuBarApp.main()
}
