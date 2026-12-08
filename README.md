# lidless

Keep AI coding agents (Claude Code, Codex, …) running on a MacBook with the lid closed — safely.
Open source, early development. *Working name; may change.*

## Layout

```
Sources/LidlessCore/      Pure logic (no UI, no root, no network)
  HookEvent.swift         Parse Claude Code hook JSON
  Policy.swift            Decide: stay awake or allow sleep
  SessionTracker.swift    Track agent sessions (idle / working / waiting), prune crashed ones
  BridgeProtocol.swift    Bridge ↔ app messages: one JSON object per line
  HookOutput.swift        Turn the app's answer into Claude Code hook output (fail-safe)
  UnixSocket.swift        Local Unix socket server (app) and client (bridge)
  BridgeRunner.swift      Bridge logic: config, payload shrinking, fail-safe flow
  HookInstaller.swift     Add/remove lidless-bridge in Claude Code's settings JSON (only our entries)
  ClaudeSettingsFile.swift  Safe file edits: backup, atomic replace, symlinks, permissions
  LidlessCLI.swift        The `lidless` command's logic
  Watchdog.swift          Root helper's lease: awake only while the app keeps renewing
  HelperProtocol.swift    App ↔ root helper messages (versioned JSON)
  HelperService.swift     Root helper's brain: watchdog + reconcile loop (retries failed pmset)
  HeartbeatPlanner.swift  App side: policy decision → keepAwake / allowSleep messages
  Pmset.swift             pmset arguments and output parsing
Sources/lidless-bridge/   The hook program Claude Code runs (stdin → stdout, always exit 0)
Sources/lidless/          Command-line helper (`lidless hooks install|uninstall|status`)
Sources/LidlessTestSupport/  Fakes shared by the test targets (not shipped)
Tests/LidlessCoreTests/   Unit tests (Swift Testing)
Tests/IntegrationTests/   Real components wired together (hook JSON → tracker → policy,
                          real sockets in temp folders, the real bridge binary)
spikes/                   One-off hardware experiments (run by hand)
```

## Hooking into Claude Code

```bash
swift build
.build/debug/lidless hooks install     # adds lidless-bridge to ~/.claude/settings.json
.build/debug/lidless hooks status
.build/debug/lidless hooks uninstall   # removes only lidless's entries
```

Install backs up the previous file to `settings.json.lidless-backup`, leaves every other
setting and hook alone, and refuses to touch a settings file that isn't valid JSON.
`CLAUDE_CONFIG_DIR` is honoured. Without the Lidless app running, the bridge does nothing
and Claude Code behaves exactly as before.

## How the Mac is kept awake, safely

A small root helper runs `pmset -a disablesleep 1|0`. It doesn't trust the app:

- **Lease.** The app asks for 90 s of "keep awake" and renews every 30 s. If the app
  crashes, hangs or is killed, the lease runs out and the helper turns sleep back on.
- **Backstop.** The helper refuses (and ends any lease) at ≤ 5% battery on battery power,
  or at critical heat, whatever the app says.
- **Reconcile.** Every few seconds the helper compares what it wants with what it last
  applied successfully, and retries a failed `pmset` call.
- **Start and stop.** On start and on exit the helper always turns sleep back on.

## Spikes

`spikes/lid-closed-test.sh` checks that `pmset -a disablesleep 1` keeps the Mac
running with the lid closed. It needs the charger and your password, and always
restores normal sleep at the end. Try `--dry-run` first.

Result on a MacBook Air M1 (macOS 27.2.1, on AC): **pass**. Normal settings slept
on lid close (`Clamshell Sleep` in `pmset -g log`); with sleep disabled, the Mac
logged every 5–8 s for 80 s with the lid closed and stayed online.

## Develop

Requires macOS 14+ and Xcode 16+ (Swift 6).

```bash
swift build
swift test
```

Development follows TDD: write a failing test, make it pass, then refactor.
