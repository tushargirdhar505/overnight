import os

/// Overnight's activity log, in macOS's unified log. Read it with:
///   log show --last 1h --info --predicate 'subsystem == "tech.tushargirdhar.overnight" AND process == "Overnight"'
/// Only event kinds, decisions and outcomes are logged: never commands, messages or tokens.
public enum Log {
    public static let engine = Logger(subsystem: "tech.tushargirdhar.overnight", category: "engine")
    public static let phone = Logger(subsystem: "tech.tushargirdhar.overnight", category: "phone")
}
