import Foundation

/// One row of a day's history (detailed design §7.3).
public struct TimelineRow: Equatable, Sendable, Identifiable {
    public enum Kind: Equatable, Sendable {
        case run(Run)
        case missed(Event)
        case decision(Event)
        case discovered(Event)
        case worker(Event)
        case breaker(Event)
        case budget(Event)
        case unknown(String)
    }

    public struct Run: Equatable, Sendable {
        public enum End: Equatable, Sendable {
            case ended, running, notRecorded
        }

        public var runbook: String?
        public var kind: String?
        public var entryID: String?
        public var start: Date?
        public var end: End
        /// In seconds.
        public var duration: Double?
        public var outcome: String?
        public var reason: String?
        public var tokens: Int?
    }

    public let id: String
    public let at: Date
    public let kind: Kind

    public var entryID: String? {
        switch kind {
        case .run(let run): return run.entryID
        case .decision(let event): return event.entryID
        default: return nil
        }
    }
}

/// What the ledger's moves that are somebody's decision are called by.
public let decisionReasons: Set<String> = [
    "approved", "rejected", "intake_approved", "intake_rejected", "evaluator_unavailable", "overruled",
    "cancelled", "retry", "runbook_missing",
]

/// The rows of a day, newest first.
public func timeline(_ events: [Event], runningID: String?) -> [TimelineRow] {
    var rows: [TimelineRow] = []
    var starts: [String: Event] = [:], seen = Set<String>()
    let events = events.filter { seen.insert($0.id).inserted }
    for e in events where e.event == "run.start" {
        if let run = e.runID, starts[run] == nil { starts[run] = e }
    }
    var ended = Set<String>()
    for e in events where e.event == "run.end" {
        let start = e.runID.flatMap { starts[$0] }
        if let run = e.runID { ended.insert(run) }
        rows.append(TimelineRow(id: e.id, at: start?.at.date ?? e.at.date, kind: .run(.init(
            runbook: e.runbook ?? start?.runbook, kind: e.kind ?? start?.kind, entryID: e.entryID ?? start?.entryID,
            start: start?.at.date, end: .ended,
            duration: start.map { max(0, e.at.date.timeIntervalSince($0.at.date)) } ?? e.awakeSec.map(Double.init),
            outcome: e.outcome, reason: e.reason, tokens: e.tokens))))
    }
    for e in events {
        let kind: TimelineRow.Kind
        switch e.event {
        case "run.start":
            if let run = e.runID, ended.contains(run) || starts[run]?.id != e.id { continue }
            kind = .run(.init(runbook: e.runbook, kind: e.kind, entryID: e.entryID, start: e.at.date,
                              end: e.runID != nil && e.runID == runningID ? .running : .notRecorded))
        case "run.end", "trigger.fired", "trigger.call": continue
        case "trigger.missed": kind = .missed(e)
        case "ledger.state":
            guard decisionReasons.contains(e.reason ?? "") else { continue }
            kind = .decision(e)
        case "discovery.result":
            if e.reported == 0, (e.accepted ?? 0) == 0 { continue }
            kind = .discovered(e)
        case "worker.state": kind = .worker(e)
        case "breaker.state":
            guard e.tripped == true else { continue }
            kind = .breaker(e)
        case "budget.exhausted": kind = .budget(e)
        default: kind = .unknown(e.event)
        }
        rows.append(TimelineRow(id: e.id, at: e.at.date, kind: kind))
    }
    return rows.sorted { ($0.at, $0.id) > ($1.at, $1.id) }
}

/// What a day without rows, or with gaps, says.
public enum DayRecord: Equatable, Sendable {
    case complete, nothingHappened, noRecord, mayHaveGaps
}

public func dayRecord(_ record: String?, hasEvents: Bool) -> DayRecord {
    if record == "recorded" { return hasEvents ? .complete : .nothingHappened }
    if record == "none" || record == nil, !hasEvents { return .noRecord }
    return .mayHaveGaps
}
