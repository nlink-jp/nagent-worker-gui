import Foundation

// What to read next (detailed design §5.2). The app holds the clock and
// makes the calls; every decision is here.

public enum Timing {
    public static let overview = 3.0
    public static let overviewDisplayOff = 15.0
    /// How old an overview may get, in time awake.
    public static let aged = 10.0
    public static let agedDisplayOff = 40.0
    /// The worker's heartbeat is old, too, right after waking.
    public static let afterWake = 2.0
    /// How long a list that does not match the overview stands: a newer one is
    /// being read, or the next overview catches up with it.
    public static let refresh = 4.0

    public static func interval(displayOff: Bool) -> Double { displayOff ? overviewDisplayOff : overview }
    public static func agedAfter(displayOff: Bool) -> Double { displayOff ? agedDisplayOff : aged }

    /// 10 seconds, 30, then every 60.
    public static func retryDelay(failures: Int) -> Double {
        switch failures {
        case ...1: return 10
        case 2: return 30
        default: return 60
        }
    }
}

// MARK: - Ledger

/// When to read the ledger's list. Times are seconds on a clock that does
/// not count sleep.
public struct LedgerPlan: Equatable, Sendable {
    public enum Reason: Hashable, Sendable {
        case first, changed, waitingDiffers, conditionsChanged, panelOpened, actionDone
    }

    private var wanted: Set<Reason> = []
    private var startedFor: [Reason: Double] = [:]
    private var reading = false
    private var failures = 0
    private var retryAt: Double?
    private var conditions: Set<String>?
    /// Since when the held list has been out of date.
    public private(set) var outOfDateSince: Double?

    public init() {}

    public mutating func overviewRead(_ o: Overview, held: LedgerList?, at now: Double) {
        if held == nil { wanted.insert(.first) }
        if let ledger = o.ledger, let held {
            if ledger.changed != held.changed {
                wanted.insert(.changed)
                if outOfDateSince == nil { outOfDateSince = now }
            } else {
                outOfDateSince = nil
            }
            let listed = held.entries.filter { $0.waitingFor == "operator" }.count
            if let n = ledger.waitingFor?["operator"], n != listed { wanted.insert(.waitingDiffers) }
        }
        if o.conditions.known {
            let now = Set(o.conditions.items.compactMap { c -> String? in
                ["runbook_unconfirmed", "runbook_held", "set_not_in_use", "reload_failed"].contains(c.code)
                    ? "\(c.code):\(c.subject?.name ?? "")" : nil
            })
            if let conditions, conditions != now { wanted.insert(.conditionsChanged) }
            conditions = now
        }
    }

    public mutating func want(_ reason: Reason) { wanted.insert(reason) }

    /// Whether to start a read now. One at a time; for one reason at most
    /// once a minute, except when the ledger changed or an action was done.
    public mutating func start(at now: Double) -> Bool {
        guard !reading else { return false }
        if let retryAt {
            guard now >= retryAt else { return false }
        } else {
            let due = wanted.filter { reason in
                if reason == .changed || reason == .actionDone || reason == .first { return true }
                return startedFor[reason].map { now - $0 >= 60 } ?? true
            }
            guard !due.isEmpty else { return false }
        }
        for reason in wanted { startedFor[reason] = now }
        wanted = []
        reading = true
        return true
    }

    /// `matches`: the list read is of the ledger the last overview saw.
    public mutating func finished(ok: Bool, matches: Bool = true, at now: Double) {
        reading = false
        if ok {
            outOfDateSince = matches ? nil : now
            failures = 0
            retryAt = nil
        } else {
            failures += 1
            retryAt = now + Timing.retryDelay(failures: failures)
        }
    }

    /// Whether the held list may still stand though it is out of date.
    public func isRefreshing(at now: Double) -> Bool {
        guard failures == 0, let since = outOfDateSince else { return false }
        return now - since < Timing.refresh
    }
}

// MARK: - Missed schedules

/// Follows `trigger.missed` through the events: one day at a time at launch,
/// then what is new.
public struct MissedPlan: Equatable, Sendable {
    public struct Request: Equatable, Sendable {
        public let since: String
        public let until: String
    }

    private struct Job: Equatable, Sendable {
        let since: Date
        let until: Date
        let isDay: Bool
        /// Where a further read ends: the first event's time, as given.
        var end: String?
        var calls = 0
    }

    private let baseline: Date
    private var pending: [Job]
    private var current: Job?
    private var reading = false
    private var failures = 0
    private var retryAt: Double?
    private var seenMark: String?
    private var newEvents = false
    /// Where the next read of new events starts from.
    private var lastEventAt: Date
    private var records: [String: String] = [:]
    private var daysTooLong = Set<Date>()
    private var found: [String: Event] = [:]
    public private(set) var failure: NagentFailure?

    static let overlap = 600.0
    static let callsPerDay = 20

    public init(baseline: Date, now: Date, calendar: Calendar) {
        self.baseline = baseline
        let days = daySpans(from: max(baseline, now.addingTimeInterval(-missedKeptDays * 86400)), to: now, calendar)
        pending = days.reversed().map { Job(since: $0.0, until: $0.1, isDay: true) }
        lastEventAt = calendar.startOfDay(for: now)
    }

    /// The overview's mark of the last event moved, or is seen first.
    public mutating func overviewRead(eventsChangedAt mark: String?) {
        guard let mark, mark != seenMark else { return }
        // Nothing read yet: the first day's read finds what the mark is about.
        if seenMark != nil || startedAny { newEvents = true }
        seenMark = mark
    }

    private var startedAny: Bool { reading || !records.isEmpty || failures > 0 || pending.isEmpty }

    public mutating func start(at now: Double, wall: Date, calendar: Calendar) -> Request? {
        guard !reading else { return nil }
        if let retryAt, now < retryAt { return nil }
        if current == nil {
            if newEvents {
                newEvents = false
                let since = min(lastEventAt, wall).addingTimeInterval(-Self.overlap)
                let from = max(since, wall.addingTimeInterval(-missedKeptDays * 86400))
                var spans = daySpans(from: from, to: wall, calendar)
                if !spans.isEmpty { spans[0].0 = from }
                // Oldest first: the place to go on from moves with each.
                pending = spans.map { Job(since: $0.0, until: $0.1, isDay: false) } + pending
            }
            guard !pending.isEmpty else { return nil }
            current = pending.removeFirst()
        }
        guard let job = current else { return nil }
        reading = true
        return Request(since: Timestamp.argument(job.since), until: job.end ?? Timestamp.argument(job.until))
    }

    public mutating func finished(_ result: Result<EventList, NagentFailure>, at now: Double) {
        reading = false
        guard var job = current else { return }
        switch result {
        case .failure(let failure):
            self.failure = failure
            failures += 1
            retryAt = now + Timing.retryDelay(failures: failures)
        case .success(let list):
            failure = nil
            failures = 0
            retryAt = nil
            for event in list.events {
                lastEventAt = max(lastEventAt, event.at.date)
                if event.event == "trigger.missed" { found[event.id] = event }
            }
            for day in list.days { records[day.date] = day.record }
            job.calls += 1
            if list.truncated {
                // A second whose events alone fill an answer gives the same end
                // again: there is no going on from it.
                if job.calls < Self.callsPerDay, let first = list.events.first, first.at.text != job.end {
                    job.end = first.at.text
                    current = job
                    return
                }
                daysTooLong.insert(job.since)
            }
            current = nil
        }
    }

    public func reading(now: Date, calendar: Calendar) -> AssessmentInput.Missed {
        let oldest = max(baseline, now.addingTimeInterval(-missedKeptDays * 86400))
        let days = Set(daySpans(from: oldest, to: now, calendar).map { dayName($0.0, calendar) })
        return AssessmentInput.Missed(
            events: found.values.filter { $0.at.date >= oldest }.sorted { ($0.at.date, $0.id) < ($1.at.date, $1.id) },
            daysLeft: pending.filter(\.isDay).count + (current?.isDay == true ? 1 : 0),
            failure: failure,
            daysTooLong: daysTooLong.filter { $0.addingTimeInterval(86400) >= oldest }.count,
            daysWithoutRecord: records.filter { days.contains($0.key) && $0.value != "recorded" }.count)
    }

    /// Drops what is too old to count, so that nothing grows without end.
    public mutating func prune(now: Date) {
        let oldest = now.addingTimeInterval(-(missedKeptDays + 1) * 86400)
        found = found.filter { $0.value.at.date >= oldest }
        daysTooLong = daysTooLong.filter { $0 >= oldest }
        if records.count > 60 {
            records = Dictionary(uniqueKeysWithValues: records.sorted { $0.key > $1.key }.prefix(40).map { ($0.key, $0.value) })
        }
    }
}

/// The local days a period touches, each from its midnight to the next.
public func daySpans(from: Date, to: Date, _ calendar: Calendar) -> [(Date, Date)] {
    var out: [(Date, Date)] = []
    var start = calendar.startOfDay(for: from)
    while start <= to, out.count < 400 {
        guard let next = calendar.date(byAdding: .day, value: 1, to: start) else { break }
        let end = calendar.startOfDay(for: next)
        out.append((start, end))
        start = end
    }
    return out
}

/// A day's date as nagent writes it.
public func dayName(_ date: Date, _ calendar: Calendar) -> String {
    var gregorian = Calendar(identifier: .gregorian)
    gregorian.timeZone = calendar.timeZone
    let c = gregorian.dateComponents([.year, .month, .day], from: date)
    func pad(_ n: Int, _ w: Int) -> String { String(repeating: "0", count: max(0, w - String(n).count)) + String(n) }
    return pad(c.year!, 4) + "-" + pad(c.month!, 2) + "-" + pad(c.day!, 2)
}
