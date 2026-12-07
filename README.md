# lidless

Keep AI coding agents (Claude Code, Codex, …) running on a MacBook with the lid closed — safely.
Open source, early development. *Working name; may change.*

## Layout

```
Sources/LidlessCore/      Pure logic (no UI, no root, no network)
  HookEvent.swift         Parse Claude Code hook JSON
  Policy.swift            Decide: stay awake or allow sleep
  SessionTracker.swift    Track agent sessions (idle / working / waiting), prune crashed ones
Tests/LidlessCoreTests/   Unit tests (Swift Testing)
Tests/IntegrationTests/   Real components wired together (hook JSON → tracker → policy)
```

## Develop

Requires macOS 14+ and Xcode 16+ (Swift 6).

```bash
swift build
swift test
```

Development follows TDD: write a failing test, make it pass, then refactor.
