// overnight-helper: the root helper. Started by launchd (via SMAppService), never by hand.
//
// It owns one switch, `pmset disablesleep`, and only flips it while the signed Overnight app
// keeps renewing a short lease over XPC. All logic is in OvernightCore/OvernightSystem, tested.

import Foundation
import OvernightCore
import OvernightSystem

func fail(_ failure: HelperStartup.Failure) -> Never {
    FileHandle.standardError.write(Data((failure.message + "\n").utf8))
    exit(1)
}

let requirement: String
switch HelperStartup.clientRequirement(uid: getuid(), identity: CodeSigningIdentity.current()) {
case .success(let value): requirement = value
case .failure(let failure): fail(failure)
}

let service = HelperService(control: PmsetSleepControl(), now: { .now }, safety: { SystemSafety.read() })
service.start()   // restores sleep, in case a previous helper crashed while holding it off

let server = HelperXPCServer(listener: NSXPCListener(machServiceName: HelperIdentity.machServiceName),
                             clientRequirement: requirement) { @Sendable request in service.handle(request) }
server.resume()

// Handlers run on background queues, so they must not be tied to the main thread: top-level
// code is main-actor isolated in Swift 6, and a newer runtime crashes the helper otherwise.
let ticker = DispatchSource.makeTimerSource(queue: .global())
ticker.schedule(deadline: .now() + .seconds(5), repeating: .seconds(Int(HelperStartup.tickInterval.components.seconds)))
ticker.setEventHandler { @Sendable in service.tick() }
ticker.resume()

// launchd stops us with SIGTERM: restore sleep first.
var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
    source.setEventHandler {
        service.shutdown()
        exit(0)
    }
    source.resume()
    signalSources.append(source)
}

dispatchMain()
