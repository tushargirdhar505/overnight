# Overnight

Keep AI coding agents (Claude Code, Codex) working on your MacBook with the lid closed, and
stay in control from your phone.

Overnight is a small macOS menu bar app. While an agent is working, it keeps the Mac awake,
even with the lid shut, and lets it sleep normally as soon as the work is done. When you're
away, the agent's permission questions come to your phone, and you hear about agents that
are stuck, finished, or offline.

- **Awake only while agents work.** Claude Code and Codex hooks tell Overnight when a session
  starts, works and stops. No agents working → normal sleep.
- **Safe by design.** It always lets the Mac sleep when the battery is low, when it gets too
  hot, or after a long network drop, and on battery with the lid closed unless you allow it.
  A root helper holds the keep-awake setting on a short lease: if the app crashes or quits,
  normal sleep comes back on its own within about 90 seconds.
- **Approvals on your phone.** Away from the Mac (lid closed, screen locked, or idle), the
  agent's permission questions go to Telegram with ✅ Allow / ❌ Deny buttons. No answer, or
  anything goes wrong → the normal dialog on the Mac. Overnight never allows anything by itself.
- **Watchdogs.** Warnings when an agent stops making progress or repeats the same command,
  "back online" after a network drop, and a "While you were away" summary when you return.
- **Optional ntfy** for alerts, and a Settings window for every limit.

Requires macOS 15 or later. Open source under the [MIT License](LICENSE).

## Install the download

Download it from **[overnight.tushargirdhar.tech](https://overnight.tushargirdhar.tech)**. The download is free and isn't notarized by Apple (that needs a paid developer account),
so macOS warns once:

1. Open **Overnight.dmg** and, in its window, **drag Overnight onto Applications**. Then eject
   the disk. (Opened straight from the disk or from Downloads, macOS runs a temporary copy and
   Overnight will ask you to move it.)
2. Open Overnight from Applications. macOS says *"Overnight" Not Opened*: click **Done**.
3. **System Settings → Privacy & Security**, scroll down, **Open Anyway**, then **Open**.
4. Overnight menu → **Install helper…** and enter your Mac password. The helper is copied to
   `/Library/PrivilegedHelperTools` and runs as a launchd daemon.
5. **Connect to Claude Code** (and **Connect to Codex** if you use it).

The download is signed "ad hoc" (no developer name in it), so the helper recognises the app by
its app ID rather than by a developer team. The helper can only keep the Mac awake or let it
sleep, and still refuses on low battery or heat. For the stronger team check, build it yourself
with your own (free) Apple Development certificate.

To remove everything, run `/Applications/Overnight.app/Contents/MacOS/Overnight helper uninstall`
in Terminal (it asks for your password), then delete the app.

## Privacy

Overnight has no servers, no accounts and no analytics.

- Everything runs on your Mac. Hook events go from the agent to the app over a local socket
  that only your user can open.
- If you connect a phone, messages go through **Telegram** (your own bot) and, if you turn it
  on, **ntfy** (ntfy.sh or your own server). They see what's in those messages: folder names,
  tool names, the command or file an agent wants to use, and short summaries. Common secrets
  (API keys, tokens, passwords in URLs, private keys) are hidden before anything is sent.
- Your bot token and ntfy topic are kept in your login Keychain.
- The activity log (macOS unified log) records event kinds and decisions, never commands,
  messages or tokens.

## Hooking into Claude Code

```bash
swift build
.build/debug/overnight hooks install     # adds overnight-bridge to ~/.claude/settings.json
.build/debug/overnight hooks status
.build/debug/overnight hooks uninstall   # removes only overnight's entries
```

Install backs up the previous file to `settings.json.overnight-backup`, leaves every other
setting and hook alone, and refuses to touch a settings file that isn't valid JSON.
`CLAUDE_CONFIG_DIR` is honoured. Without the Overnight app running, the bridge does nothing
and Claude Code behaves exactly as before.

## Approvals on your phone (Telegram)

When you're away from the Mac (lid closed, screen locked, or 2 minutes without keyboard or
mouse), Claude Code's permission requests go to Telegram with **Allow** and **Deny** buttons,
and you get a message when Claude finishes. At the Mac, Claude asks on screen as usual.

- Uses Claude Code's `PermissionRequest` hook, which only fires when Claude would ask you.
- Fail-safe: not paired, can't send, no answer within 9 minutes, or Overnight quits → the hook
  prints nothing and the normal dialog appears on the Mac. Overnight never allows on its own.
- Pairing: menu → **Connect phone…**, paste a token from @BotFather, then open the bot with the
  one-time link (or send the 8-character code). Only that private chat is obeyed afterwards.
- The bot token lives in the login Keychain. Messages are plain text; things that look like
  secrets (API keys, tokens, passwords, private keys) are hidden before sending. Telegram bot
  chats are not end-to-end encrypted.
- From the phone: `/status`, `/pause`, `/resume`.

## Watchdogs and the away report

- **Stuck agents:** while you're away, a working agent that sends nothing for 15 minutes, or runs
  the same shell command 5 times in a row, triggers a warning on your phone. Overnight only warns.
- **Network drops:** logged; if one lasts 30 s or more while you're away (or the lid is closed),
  you get "📶 Back online" with how long it lasted. After 5 minutes offline the Mac may sleep.
- **While you were away:** come back after 30+ minutes and you get a summary (agents, tools,
  approvals, stuck warnings, early sleeps, network drops) on your phone and in the menu.
- **"Finished"** messages need the lid closed or the screen locked (approvals still go to the
  phone after 2 minutes idle).
- **ntfy (optional):** Phone window → "Also send alerts with ntfy". Overnight makes a random topic
  (kept in the Keychain); subscribe to it in the ntfy app. Alerts only; approvals stay on Telegram.

## Codex

Overnight works with OpenAI's Codex too. Overnight menu → **Connect to Codex** adds its hooks to
`~/.codex/hooks.json` (or `$CODEX_HOME/hooks.json`), keeping any hooks you already have. Then
approve them once in Codex (Settings → Hooks, or `/hooks` in the CLI): Codex skips new or
changed hooks until you trust them. Codex sessions show as "Codex · folder" in the menu and on
your phone, and phone approvals and watchdogs work the same as for Claude Code.

## Settings

Menu → **Settings…** (⌘,). Every change is saved and used at once.

**Start Overnight when I log in** (off by default) adds Overnight to System Settings → General →
Login Items, so it's running again after a restart.


| Setting | Default | Range |
|---|---|---|
| Sleep at or below this battery charge (on battery) | 10% | 5–50% |
| Stay awake with the lid closed on battery | off | |
| Let the Mac sleep after this long offline | 5 min | 1–30 min |
| Count me away (approvals to the phone) after this long idle | 2 min | 1–30 min |
| Warn when an agent makes no progress for | 15 min | 5–120 min |
| Warn when the same command runs this many times in a row | 5 | 3–20 |
| Send "While you were away" after | 30 min | 10–240 min |

Overheating always lets the Mac sleep; that can't be turned off.

## Activity log

Overnight logs hook events, approval routing, network drops and alert results (never commands,
messages or tokens) to the macOS unified log:

```bash
/usr/bin/log show --last 1h --info --predicate 'subsystem == "tech.tushargirdhar.overnight" AND process == "Overnight"'
```

(Use `/usr/bin/log`: in zsh, `log` is a different built-in command. The `process` filter
hides lines from the test suite, which logs under the same name.)

## How the Mac is kept awake, safely

A small root helper runs `pmset -a disablesleep 1|0`. It doesn't trust the app:

- **Lease.** The app asks for 90 s of "keep awake" and renews every 30 s. If the app
  crashes, hangs or is killed, the lease runs out and the helper turns sleep back on.
- **Backstop.** The helper refuses (and ends any lease) at ≤ 5% battery on battery power,
  or at critical heat, whatever the app says.
- **Reconcile.** Every few seconds the helper compares what it wants with what it last
  applied successfully, and retries a failed `pmset` call.
- **Start and stop.** On start and on exit the helper always turns sleep back on.
- **Who may talk to it.** Over XPC, the helper accepts only the Overnight app signed by the
  same Apple team, and the app accepts only the matching signed helper.

## Build and install the app

You need an "Apple Development" signing certificate (Xcode → Settings → Accounts →
Manage Certificates; a free Apple ID works). The root helper refuses to run unsigned.

```bash
security find-identity -v -p codesigning            # copy your identity's hash or name
scripts/build-app.sh --identity "Apple Development: …"
build/Overnight.app/Contents/MacOS/Overnight helper install   # then approve in System Settings
open build/Overnight.app                                    # menu bar app; then "Connect to Claude Code"
build/Overnight.app/Contents/MacOS/Overnight keep-awake 60
build/Overnight.app/Contents/MacOS/Overnight helper uninstall
```

Inside the bundle, `overnight` and `overnight-bridge` live in `Contents/Helpers/`: macOS file
names ignore case, so `Contents/MacOS/overnight` would overwrite the app's `Overnight`.

To make the public download (ad-hoc signed, no name in the signature) as a disk image:

```bash
scripts/build-app.sh --identity - --release --output dist
scripts/make-dmg.sh dist/Overnight.app dist/Overnight.dmg
```

Emergency off switch, whatever state things are in: `sudo pmset -a disablesleep 0`, and
remove Overnight under System Settings → General → Login Items.

## Spikes

`spikes/lid-closed-test.sh` checks that `pmset -a disablesleep 1` keeps the Mac
running with the lid closed. It needs the charger and your password, and always
restores normal sleep at the end. Try `--dry-run` first.

Result on a MacBook Air M1 (macOS 27.2.1, on AC): **pass**. Normal settings slept
on lid close (`Clamshell Sleep` in `pmset -g log`); with sleep disabled, the Mac
logged every 5–8 s for 80 s with the lid closed and stayed online.

`spikes/helper-lid-test.sh` repeats it through the installed app and root helper (no sudo).
Result on the same Mac: **pass**. 21 closed-lid checks, max gap 8 s, normal sleep restored
afterwards. The network dropped for ~20 s about 110 s after closing (no sleep in the power
log); to investigate with the offline guard. Killing the app with `kill -9` mid-run: the
helper restored sleep on its own 85 s later.

## Layout

```
Sources/OvernightCore/      Pure logic (no UI, no root, no network)
  HookEvent.swift         Parse Claude Code hook JSON
  Policy.swift            Decide: stay awake or allow sleep
  SessionTracker.swift    Track agent sessions (idle / working / waiting), prune crashed ones
  BridgeProtocol.swift    Bridge ↔ app messages: one JSON object per line
  HookOutput.swift        Turn the app's answer into Claude Code hook output (fail-safe)
  UnixSocket.swift        Local Unix socket server (app) and client (bridge)
  BridgeRunner.swift      Bridge logic: config, payload shrinking, fail-safe flow
  HookInstaller.swift     Add/remove overnight-bridge in Claude Code's settings JSON (only our entries)
  ClaudeSettingsFile.swift  Safe file edits: backup, atomic replace, symlinks, permissions
  OvernightCLI.swift        The `overnight` command's logic
  Watchdog.swift          Root helper's lease: awake only while the app keeps renewing
  HelperProtocol.swift    App ↔ root helper messages (versioned JSON)
  HelperService.swift     Root helper's brain: watchdog + reconcile loop (retries failed pmset)
  HeartbeatPlanner.swift  App side: policy decision → keepAwake / allowSleep messages
  Pmset.swift             pmset arguments and output parsing
Sources/OvernightSystem/    macOS adapters, tested against the real system
  ProcessRunner.swift     Run a program with a timeout
  PmsetSleepControl.swift Real pmset, with read-back (pmset exits 0 even when it refuses!)
  SystemSafety.swift      Battery (IOKit) and heat, for the helper's own backstop
  CodeSigning.swift       Code-signing requirements and "who signed me"
  HelperXPC.swift         App ↔ helper XPC; each side checks the other's signature
  HelperStartup.swift     Helper refuses to start unless root and team-signed
  AppCommands.swift       The app's terminal commands (install helper, keep-awake, status)
  AppEngine.swift         The app's brain: hook events → sessions → policy → helper heartbeats
  BridgeDirectory.swift   The socket's private folder (0700)
  Readers.swift           Lid state (IOKit) and network (NWPathMonitor)
  MenuText.swift          Every word and icon the menu shows
  SMAppServiceInstaller.swift  Registers the helper with launchd via SMAppService
Sources/OvernightApp/       Overnight.app: menu bar UI (SwiftUI), or terminal commands when given one
Sources/overnight-helper/   The root helper (launchd + SMAppService)
Sources/overnight-bridge/   The hook program Claude Code runs (stdin → stdout, always exit 0)
Sources/overnight/          Command-line helper (`overnight hooks install|uninstall|status`)
Sources/OvernightTestSupport/  Fakes shared by the test targets (not shipped)
Tests/OvernightCoreTests/   Unit tests (Swift Testing)
Tests/OvernightSystemTests/ System adapter tests: fakes plus real pmset (read-only), battery, XPC
Tests/IntegrationTests/   Real components wired together (hook JSON → tracker → policy,
                          real sockets in temp folders, the real bridge binary)
Resources/                Info.plist, the helper's launchd plist, the app icon, the .dmg background
scripts/build-app.sh      Assemble and sign Overnight.app
scripts/make-dmg.sh       Pack Overnight.app into Overnight.dmg (drag-to-Applications window)
design/                   App icon and .dmg background artwork, and the scripts that draw them
website/                  overnight.tushargirdhar.tech (Next.js, deployed to GitHub Pages)
spikes/                   One-off hardware experiments (run by hand)
```

## Develop

Requires macOS 15+ and Xcode 16+ (Swift 6).

```bash
swift build
swift test
```

Development follows TDD: write a failing test, make it pass, then refactor.

## License

[MIT](LICENSE) © 2026 Tushar Girdhar
