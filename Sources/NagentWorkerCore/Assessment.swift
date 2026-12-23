import Foundation

/// The one state the menu bar shows (architecture §3), in order of precedence.
public enum AppState: String, CaseIterable, Sendable {
    case unreadable, problem, partlyUnreadable, stopped, running, normal
}

/// One thing in the panel's first section.
public struct Item: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        case workerNotResponding
        case workerNotRunning
        case condition(Condition)
        /// The set on disk does not load, while the worker may go on with
        /// the one it had.
        case runbookSetOnDisk(ForeignText)
        case failure(LedgerEntry)
        case missed(Event)
        case task(LedgerEntry)
    }

    public let id: String
    public let kind: Kind
    public let since: Date?
    /// Set for a past event: what "acknowledge" marks.
    public let past: PastEvent?
}

public enum StoppedReason: Equatable, Sendable {
    case paused, stopping, stopped, notRegistered
}

/// Why the app cannot tell whether there is a problem or a decision to make.
public enum PartialReason: Equatable, Hashable, Sendable {
    case starting
    /// It answers, but is of a version before the conditions: it needs a restart.
    case workerOutdated
    case processUnknown
    /// Started by hand and not answering yet: seen once.
    case notRespondingYet
    case conditionsTruncated
    case ledgerNotRead(NagentFailure?)
    case entriesUnreadable(Int)
    case failuresNotListed
    case waitingNotKnown
    case readingEarlierRecords(daysLeft: Int)
    case eventsNotRead(NagentFailure)
    /// A day with more events than are read.
    case dayTooLong
}

extension NagentFailure: Hashable {
    public func hash(into hasher: inout Hasher) { hasher.combine(String(describing: self)) }
}

public enum Note: Equatable, Sendable {
    case startedByHand
    case conditionsNotKnown
    case condition(Condition)
    case runbookSetNotLoaded(ForeignText)
    case recordMissing(days: Int)
    case listBeingReread
    case setsMayDiffer
    case tasksNotListed(Int)

    /// What nagent said about it.
    public var detail: ForeignText? {
        switch self {
        case .condition(let c): return c.detail
        case .runbookSetNotLoaded(let text): return text
        default: return nil
        }
    }
}

/// What has been read, and how current it is.
public struct AssessmentInput: Sendable {
    public enum OverviewReading: Equatable, Sendable {
        case none(NagentFailure?)
        case current(Overview)
        /// The last read is too long ago, or the Mac has just woken.
        case aged
    }

    public struct Ledger: Equatable, Sendable {
        public var list: LedgerList?
        /// `--state failed`, read when the list left failures out.
        public var failed: LedgerList?
        public var failure: NagentFailure?
        /// A newer list is being read and has not taken long. What the held
        /// one says stands until it is here.
        public var refreshing: Bool

        public init(list: LedgerList? = nil, failed: LedgerList? = nil, failure: NagentFailure? = nil, refreshing: Bool = false) {
            self.list = list
            self.failed = failed
            self.failure = failure
            self.refreshing = refreshing
        }
    }

    public struct Missed: Equatable, Sendable {
        public var events: [Event]
        public var daysLeft: Int
        public var failure: NagentFailure?
        public var daysTooLong: Int
        /// Days of the period whose record is `none` or `partial`.
        public var daysWithoutRecord: Int

        public init(events: [Event] = [], daysLeft: Int = 0, failure: NagentFailure? = nil, daysTooLong: Int = 0, daysWithoutRecord: Int = 0) {
            self.events = events
            self.daysLeft = daysLeft
            self.failure = failure
            self.daysTooLong = daysTooLong
            self.daysWithoutRecord = daysWithoutRecord
        }
    }

    public var overview: OverviewReading
    /// The overview before this one, too, said that a worker started by hand
    /// does not answer.
    public var notRespondingBefore: Bool
    public var ledger: Ledger
    public var missed: Missed
    public var acknowledgements: Acknowledgements
    public var now: Date

    public init(overview: OverviewReading, notRespondingBefore: Bool = false, ledger: Ledger, missed: Missed,
                acknowledgements: Acknowledgements, now: Date) {
        self.overview = overview
        self.notRespondingBefore = notRespondingBefore
        self.ledger = ledger
        self.missed = missed
        self.acknowledgements = acknowledgements
        self.now = now
    }
}

public struct Assessment: Equatable, Sendable {
    public var state: AppState
    public var problems: [Item]
    public var waiting: [Item]
    /// nil when it is not known: shown as "?", never as 0.
    public var waitingCount: Int?
    public var partial: [PartialReason]
    public var stopped: StoppedReason?
    public var notes: [Note]
    /// Why there is no overview, when the state is unreadable.
    public var failure: NagentFailure?
    /// Entries that can be overruled or retried and are no problem now.
    public var recoverable: [LedgerEntry]
    /// No runbook to run: not the same as all being well.
    public var nothingToRun: Bool
    /// The worker is down though the operator wants it to run (for the
    /// notifier). A worker that was paused and hangs is a problem, too, but no
    /// one is told of it.
    public var workerDown: Bool
}

public func isUnresponsiveByHand(_ overview: Overview) -> Bool {
    overview.worker.process == "by_hand" && !overview.worker.responding
}

public func assess(_ input: AssessmentInput) -> Assessment {
    var a = Assessment(state: .normal, problems: [], waiting: [], waitingCount: nil, partial: [], stopped: nil,
                       notes: [], failure: nil, recoverable: [], nothingToRun: false, workerDown: false)
    let failures = openFailures(input)
    a.problems += failures.items
    a.problems += openMissed(input)

    guard case .current(let overview) = input.overview else {
        if case .none(let failure) = input.overview { a.failure = failure }
        a.state = .unreadable
        a.problems.sort(by: newestFirst)
        return a
    }

    judgeWorker(overview, input, &a)
    judgeConditions(overview, input, &a)
    judgeLedger(overview, input, failuresFromFullList: failures.fromFullList, &a)
    judgeMissed(input, &a)
    countWaiting(overview, input, &a)

    a.problems.sort(by: newestFirst)
    a.waiting.sort(by: newestFirst)
    if !a.problems.isEmpty {
        a.state = .problem
    } else if !a.partial.isEmpty {
        a.state = .partlyUnreadable
    } else if a.stopped != nil {
        a.state = .stopped
    } else if overview.running != nil {
        a.state = .running
    }
    return a
}

// MARK: - Worker and conditions (§4.1, §4.2)

private func judgeWorker(_ o: Overview, _ input: AssessmentInput, _ a: inout Assessment) {
    func down(_ kind: Item.Kind, _ id: String) {
        a.problems.append(Item(id: id, kind: kind, since: o.worker.heartbeatAt?.date, past: nil))
        a.workerDown = o.worker.desired == "running"
    }
    // null comes with the condition desired_unreadable, a problem of its own.
    let desired = o.worker.desired ?? "running"
    let stopped: StoppedReason?
    switch desired {
    case "running": stopped = nil
    case "paused": stopped = .paused
    case "stopped": stopped = .stopping
    default:
        a.partial.append(.processUnknown)
        return
    }
    switch o.worker.process {
    case "running":
        a.stopped = stopped
    case "starting":
        a.stopped = stopped
        a.partial.append(.starting)
    case "not_responding":
        down(.workerNotResponding, "worker")
    case "not_running":
        if let stopped { a.stopped = stopped == .stopping ? .stopped : stopped } else { down(.workerNotRunning, "worker") }
    case "stopped":
        a.stopped = .stopped
    case "not_registered":
        a.stopped = .notRegistered
    case "by_hand":
        a.notes.append(.startedByHand)
        if o.worker.responding {
            a.stopped = stopped
        } else if input.notRespondingBefore {
            down(.workerNotResponding, "worker")
        } else {
            a.partial.append(.notRespondingYet)
        }
    default:
        a.partial.append(.processUnknown)
    }
}

private func judgeConditions(_ o: Overview, _ input: AssessmentInput, _ a: inout Assessment) {
    let waitingKnown = o.ledger?.waitingFor?["operator"] != nil
    var seen: [String: Int] = [:]
    for c in o.conditions.items {
        let name = "condition:\(c.code):\(c.subject?.kind ?? ""):\(c.subject?.name ?? "")"
        let nth = seen[name, default: 0]
        seen[name] = nth + 1
        let item = Item(id: nth == 0 ? name : "\(name)#\(nth)", kind: .condition(c), since: c.since?.date, past: nil)
        switch c.level {
        case "info": a.notes.append(.condition(c))
        case "waiting":
            // It counts the same entries as the ledger's list.
            if c.code == "entries_not_evaluated", waitingKnown { continue }
            a.waiting.append(item)
        default: a.problems.append(item)
        }
    }
    let codes = Set(o.conditions.items.map(\.code))
    a.nothingToRun = !codes.isDisjoint(with: ["no_runbook_set", "no_runbooks"])

    if !o.conditions.known {
        switch o.worker.process {
        case "running": a.partial.append(.workerOutdated)
        case "by_hand" where o.worker.responding: a.partial.append(.workerOutdated)
        case "starting": break
        default: a.notes.append(.conditionsNotKnown)
        }
    }
    if o.conditions.truncated == true { a.partial.append(.conditionsTruncated) }

    if let error = input.ledger.list?.runbookError {
        if o.conditions.known {
            if !codes.contains("no_runbook_set") {
                a.problems.append(Item(id: "set-on-disk", kind: .runbookSetOnDisk(error), since: nil, past: nil))
            }
        } else {
            a.notes.append(.runbookSetNotLoaded(error))
        }
    }
}

// MARK: - Failures and missed schedules (§4.3, §4.4)

private func openFailures(_ input: AssessmentInput) -> (items: [Item], fromFullList: Bool) {
    let ledger = input.ledger
    var source = ledger.list
    var full = false
    if ledger.list?.omitted.hasSome("failed") == true, let failed = ledger.failed, failed.changed == ledger.list?.changed {
        source = failed
        full = true
    }
    let items = (source?.entries ?? []).compactMap { entry -> Item? in
        guard let past = PastEvent(failure: entry), input.acknowledgements.isOpen(past) else { return nil }
        return Item(id: past.id, kind: .failure(entry), since: past.at, past: past)
    }
    return (items, full)
}

/// The reasons that show only in the history: the runbook itself is a
/// decision to make, or nothing has to be done.
private let quietReasons: Set<String> = [
    "unconfirmed", "model_set_held", "asleep", "stopped", "previous_running", "clock_changed", "no_such_time",
]

public let missedKeptDays = 30.0

private func openMissed(_ input: AssessmentInput) -> [Item] {
    input.missed.events.compactMap { event in
        guard let past = PastEvent(missed: event), input.acknowledgements.isOpen(past),
              input.now.timeIntervalSince(past.at) <= missedKeptDays * 86400,
              !quietReasons.contains(event.reason ?? "") else { return nil }
        return Item(id: past.id, kind: .missed(event), since: past.at, past: past)
    }
}

private func judgeMissed(_ input: AssessmentInput, _ a: inout Assessment) {
    let missed = input.missed
    if let failure = missed.failure {
        a.partial.append(.eventsNotRead(failure))
    } else if missed.daysLeft > 0 {
        a.partial.append(.readingEarlierRecords(daysLeft: missed.daysLeft))
    }
    if missed.daysTooLong > 0 { a.partial.append(.dayTooLong) }
    if missed.daysWithoutRecord > 0 { a.notes.append(.recordMissing(days: missed.daysWithoutRecord)) }
}

/// The overview's counts, when they were made for the ledger as it is now.
private func currentCounts(_ o: Overview) -> Counts? {
    guard let ledger = o.ledger, let changed = ledger.changed, changed == ledger.counted else { return nil }
    return ledger.counts
}

private func isCurrent(_ list: LedgerList?, _ o: Overview) -> Bool {
    guard let list, let changed = list.changed else { return false }
    return changed == o.ledger?.changed
}

private func judgeLedger(_ o: Overview, _ input: AssessmentInput, failuresFromFullList: Bool, _ a: inout Assessment) {
    let ledger = input.ledger
    let unreadable = max(ledger.list?.unreadable ?? 0, o.ledger?.unreadable ?? 0)
    if unreadable > 0 { a.partial.append(.entriesUnreadable(unreadable)) }

    let current = isCurrent(ledger.list, o)
    if !current, !(ledger.refreshing && ledger.list != nil) {
        let none = currentCounts(o)?["failed"] == 0 && o.ledger?.unreadable == 0
        // The number alone would stand beside a list that names nobody.
        let waits = (o.ledger?.waitingFor?["operator"] ?? 0) > 0
        if !none || waits { a.partial.append(.ledgerNotRead(ledger.failure)) }
    }
    if ledger.list?.omitted.hasSome("failed") == true, !failuresFromFullList, !ledger.refreshing {
        a.partial.append(.failuresNotListed)
    }

    let shown = Set(a.problems.compactMap { item -> String? in
        if case .failure(let entry) = item.kind { return entry.id }
        return nil
    })
    a.recoverable = (ledger.list?.entries ?? []).filter { entry in
        entry.overrulable == true || (entry.failureID != nil && !shown.contains(entry.id))
    }
}

// MARK: - Decisions (§4.5)

private func countWaiting(_ o: Overview, _ input: AssessmentInput, _ a: inout Assessment) {
    let ledger = input.ledger
    let tasks = (ledger.list?.entries ?? []).filter { $0.waitingFor == "operator" }
    a.waiting += tasks.map { Item(id: "task:\($0.id)", kind: .task($0), since: $0.ingestedAt.date, past: nil) }

    let current = isCurrent(ledger.list, o)
    let listed = current && ledger.list?.runbookError == nil ? tasks.count : nil
    let taskCount: Int?
    if let n = o.ledger?.waitingFor?["operator"] {
        taskCount = n
        if let list = ledger.list, n != tasks.count {
            // Without the set on disk nagent does not tell who an entry waits for.
            a.notes.append(!current || ledger.refreshing ? .listBeingReread : list.runbookError == nil ? .setsMayDiffer : .tasksNotListed(n))
        }
    } else if currentCounts(o)?["review"] == 0, o.ledger?.unreadable == 0 {
        taskCount = 0
    } else if let listed {
        taskCount = listed
    } else {
        taskCount = nil
        if !(ledger.refreshing && ledger.list?.runbookError == nil && ledger.list != nil) { a.partial.append(.waitingNotKnown) }
    }

    let conditions = a.waiting.compactMap { item -> Condition? in
        if case .condition(let c) = item.kind { return c }
        return nil
    }
    let runbooks = conditions.filter { $0.code == "runbook_unconfirmed" }.count
    let runbookCount: Int?
    if o.conditions.known && o.conditions.truncated != true {
        runbookCount = runbooks
    } else {
        runbookCount = o.worker.process == "not_registered" ? 0 : nil
    }
    if let taskCount, let runbookCount {
        a.waitingCount = taskCount + runbookCount + (conditions.count - runbooks)
    }
}

// MARK: - Order (§4.7)

/// Newest first; what has no time comes before what has one.
private func newestFirst(_ a: Item, _ b: Item) -> Bool {
    switch (a.since, b.since) {
    case (nil, nil): return a.id < b.id
    case (nil, _): return true
    case (_, nil): return false
    case (let x?, let y?): return x == y ? a.id < b.id : x > y
    }
}

/// Past events of one runbook and kind, in one row; anything else alone.
public struct ItemGroup: Equatable, Sendable, Identifiable {
    public let id: String
    public let items: [Item]
    public var past: [PastEvent] { items.compactMap(\.past) }
}

public func grouped(_ items: [Item]) -> [ItemGroup] {
    var order: [String] = [], members: [String: [Item]] = [:]
    for item in items {
        let key: String
        switch item.kind {
        case .failure(let entry): key = "failures:\(entry.runbook ?? "")"
        case .missed(let event): key = "missed:\(event.schedule ?? ""):\(event.reason ?? "")"
        default: key = item.id
        }
        if members[key] == nil { order.append(key) }
        members[key, default: []].append(item)
    }
    return order.map { ItemGroup(id: $0, items: members[$0]!) }
}
