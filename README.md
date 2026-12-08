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
Sources/lidless-bridge/   The hook program Claude Code runs (stdin → stdout, always exit 0)
Sources/lidless/          Command-line helper (`lidless hooks install|uninstall|status`)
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
