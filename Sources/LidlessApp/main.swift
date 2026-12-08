// The Lidless app (Contents/MacOS/Lidless in Lidless.app). For now: terminal commands
// to install and drive the root helper. The menu bar UI comes later.

import Foundation
import LidlessCore
import LidlessSystem

// Only trust a helper signed by the same team as this app (identifier-only for unsigned dev builds,
// which the helper rejects anyway).
let team = CodeSigningIdentity.current()?.teamID
let helperRequirement = (try? CodeRequirement.make(identifier: HelperIdentity.helperIdentifier, teamID: team))
    ?? #"identifier "dev.lidless.helper""#

let commands = AppCommands(
    installer: SMAppServiceInstaller(),
    helper: HelperXPCClient(serverRequirement: helperRequirement),
    sleep: { try? await Task.sleep(for: $0) },
    now: { .now },
    print: { line in FileHandle.standardOutput.write(Data((line + "\n").utf8)) })

exit(await commands.run(Array(CommandLine.arguments.dropFirst())))
