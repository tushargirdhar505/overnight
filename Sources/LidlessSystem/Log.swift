import os

/// Lidless's activity log, in macOS's unified log. Read it with:
///   log show --last 1h --info --predicate 'subsystem == "dev.lidless.app" AND process == "Lidless"'
/// Only event kinds, decisions and outcomes are logged: never commands, messages or tokens.
enum Log {
    static let engine = Logger(subsystem: "dev.lidless.app", category: "engine")
    static let phone = Logger(subsystem: "dev.lidless.app", category: "phone")
}
