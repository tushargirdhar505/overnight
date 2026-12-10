import Foundation

// MARK: - Offline

public enum OfflineEvent: Equatable, Sendable {
    case wentOffline
    /// Back online after a drop worth mentioning.
    case cameBack(after: Duration, lidClosed: Bool)
    /// Back within `OfflineTracker.minimumReported`: not worth a message.
    case cameBackQuickly
}

/// Turns online/offline readings into "went offline" and "back after N" events.
public struct OfflineTracker: Sendable {
    public static let minimumReported: Duration = .seconds(30)

    private var offlineSince: ContinuousClock.Instant?
    private var lidClosedWhileOffline = false

    public init() {}

    public mutating func update(online: Bool, lidClosed: Bool, at time: ContinuousClock.Instant) -> OfflineEvent? {
        if !online {
            lidClosedWhileOffline = lidClosedWhileOffline || lidClosed
            guard offlineSince == nil else { return nil }
            offlineSince = time
            return .wentOffline
        }
        guard let since = offlineSince else { return nil }
        let lid = lidClosedWhileOffline
        offlineSince = nil
        lidClosedWhileOffline = false
        let duration = time - since
        return duration < Self.minimumReported ? .cameBackQuickly : .cameBack(after: duration, lidClosed: lid)
    }
}

// MARK: - Away report

/// What happened while you were away, for the "while you were away" message.
public struct AwayReport: Equatable, Sendable {
    public struct Session: Equatable, Sendable {
        public let folder: String?
        public let toolUses: Int
        /// From its first to its last event while you were away.
        public let activeFor: Duration
        /// Its last turn ended with nothing left running.
        public let finished: Bool

        public init(folder: String?, toolUses: Int, activeFor: Duration, finished: Bool) {
            self.folder = folder
            self.toolUses = toolUses
            self.activeFor = activeFor
            self.finished = finished
        }
    }

    public struct Approvals: Equatable, Sendable {
        public var allowed = 0, denied = 0, expired = 0
        public init(allowed: Int = 0, denied: Int = 0, expired: Int = 0) {
            self.allowed = allowed
            self.denied = denied
            self.expired = expired
        }
        public var total: Int { allowed + denied + expired }
    }

    public struct Offline: Equatable, Sendable {
        public var times = 0
        public var total: Duration = .zero
        public init(times: Int = 0, total: Duration = .zero) {
            self.times = times
            self.total = total
        }
    }

    public let awayFor: Duration
    public let sessions: [Session]
    public let approvals: Approvals
    public let stuckWarnings: Int
    /// Why the Mac was allowed to sleep while agents were working, each reason once.
    public let sleeps: [SleepReason]
    public let offline: Offline
}

/// Collects events while you're away; hands over a report when you come back.
public struct AwayJournal: Sendable {
    /// Shorter absences don't get a report.
    public static let minimumAway: Duration = .seconds(30 * 60)

    private struct SessionLog: Sendable {
        let order: Int
        var folder: String?
        var toolUses = 0
        var first: ContinuousClock.Instant
        var last: ContinuousClock.Instant
        var finished = false
    }

    private var awaySince: ContinuousClock.Instant?
    private var sessions: [String: SessionLog] = [:]
    private var approvals = AwayReport.Approvals()
    private var stuck = 0
    private var sleeps: [SleepReason] = []
    private var offline = AwayReport.Offline()

    public var minimumAway: Duration

    public init(minimumAway: Duration = AwayJournal.minimumAway) {
        self.minimumAway = minimumAway
    }

    public var isAway: Bool { awaySince != nil }

    /// Call with every reading. Returns the report when you come back, if there's one.
    public mutating func update(away: Bool, at time: ContinuousClock.Instant) -> AwayReport? {
        if away {
            if awaySince == nil { start(at: time) }
            return nil
        }
        guard let since = awaySince else { return nil }
        defer { awaySince = nil }
        let awayFor = time - since
        guard awayFor >= minimumAway else { return nil }
        let report = AwayReport(
            awayFor: awayFor,
            sessions: sessions.values.sorted { $0.order < $1.order }.map {
                AwayReport.Session(folder: $0.folder, toolUses: $0.toolUses, activeFor: $0.last - $0.first,
                                   finished: $0.finished)
            },
            approvals: approvals, stuckWarnings: stuck, sleeps: sleeps, offline: offline)
        let empty = report.sessions.isEmpty && approvals.total == 0 && stuck == 0 && sleeps.isEmpty && offline.times == 0
        return empty ? nil : report
    }

    private mutating func start(at time: ContinuousClock.Instant) {
        awaySince = time
        sessions = [:]
        approvals = AwayReport.Approvals()
        stuck = 0
        sleeps = []
        offline = AwayReport.Offline()
    }

    public mutating func record(_ event: HookEvent, at time: ContinuousClock.Instant) {
        guard isAway, event.kind != .sessionEnd else { return }
        var log = sessions[event.sessionID] ?? SessionLog(order: sessions.count, first: time, last: time)
        if log.folder == nil { log.folder = StuckDetector.folder(event.cwd) }
        log.last = time
        switch event.kind {
        case .preToolUse:
            log.toolUses += 1
            log.finished = false
        case .stop:
            log.finished = (event.backgroundTaskCount ?? 0) == 0
        case .userPromptSubmit:
            log.finished = false
        default:
            break
        }
        sessions[event.sessionID] = log
    }

    /// nil: nobody answered in time, so it went to the Mac.
    public mutating func recordApproval(_ answer: ApprovalAnswer?) {
        guard isAway else { return }
        switch answer {
        case .allow: approvals.allowed += 1
        case .deny: approvals.denied += 1
        case nil: approvals.expired += 1
        }
    }

    public mutating func recordStuck() {
        if isAway { stuck += 1 }
    }

    public mutating func recordSleep(_ reason: SleepReason) {
        if isAway, !sleeps.contains(reason) { sleeps.append(reason) }
    }

    public mutating func recordOffline(_ duration: Duration) {
        guard isAway else { return }
        offline.times += 1
        offline.total += duration
    }
}
