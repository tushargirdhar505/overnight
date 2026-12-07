# lidless

Keep AI coding agents (Claude Code, Codex, …) running on a MacBook with the lid closed — safely.
Open source, early development. *Working name; may change.*

## Layout

```
Sources/LidlessCore/      Pure logic (no UI, no root, no network)
  HookEvent.swift         Parse Claude Code hook JSON
  Policy.swift            Decide: stay awake or allow sleep
Tests/LidlessCoreTests/   Unit tests (Swift Testing)
```

## Develop

Requires macOS 14+ and Xcode 16+ (Swift 6).

```bash
swift build
swift test
```

Development follows TDD: write a failing test, make it pass, then refactor.
