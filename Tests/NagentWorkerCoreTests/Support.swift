import Foundation
@testable import NagentWorkerCore

// Answers are made as JSON and read by the contract, so that a test cannot
// build a state nagent could not give.

typealias JSON = [String: Any]

func data(_ json: Any) -> Data { try! JSONSerialization.data(withJSONObject: json) }

let t0 = Timestamp("2026-12-23T12:00:00Z")!.date
let day = 86400.0

func iso(_ offset: Double) -> String { Timestamp.argument(t0.addingTimeInterval(offset)) }

var tokyo: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return c
}

func text(_ s: String, _ from: String = "task") -> JSON { ["text": s, "from": from] }

func condition(_ code: String, _ level: String, subject: JSON? = nil, values: JSON? = nil) -> JSON {
    ["code": code, "level": level, "subject": subject ?? NSNull(), "values": values ?? NSNull(), "detail": NSNull(), "since": iso(-100)]
}

func overviewJSON(process: String = "running", responding: Bool? = nil, desired: String? = "running", known: Bool? = nil,
                  truncated: Bool = false, conditions: [JSON] = [], running: JSON? = nil, counts: [String: Int] = [:],
                  operatorCount: Int?? = nil, unreadable: Int = 0, changed: String = "1", counted: String = "1",
                  ledger: Bool = true) -> JSON {
    let answers = responding ?? (process == "running")
    let all = ["review": 0, "queued": 0, "running": 0, "done": 0, "failed": 0, "rejected": 0, "stopped": 0].merging(counts) { $1 }
    let waiting: Any
    switch operatorCount {
    case .none: waiting = answers ? ["operator": all["review"]!, "evaluator": 0, "retry": 0] as Any : NSNull()
    case .some(.none): waiting = NSNull()
    case .some(.some(let n)): waiting = ["operator": n, "evaluator": 0, "retry": 0]
    }
    return [
        "schema": 1, "nagent": "v0.20.0", "at": iso(0),
        "worker": ["process": process, "responding": answers, "desired": desired ?? NSNull(), "version": "v0.20.0",
                   "heartbeat_at": iso(-1), "runbooks": 1, "events_changed_at": iso(-60)] as JSON,
        "next": [] as [Any], "held": [] as [Any],
        "conditions": ["known": known ?? answers, "truncated": truncated, "items": conditions] as JSON,
        "today": ["tokens": ["used": 0, "max": 10]] as JSON,
        "running": running ?? NSNull(),
        "ledger": ledger ? ["counts": all, "waiting_for": waiting, "unreadable": unreadable, "changed": changed, "counted": counted] as JSON : NSNull(),
    ]
}

func overview(_ json: JSON = overviewJSON()) -> Overview { try! decodeAnswer(Overview.self, from: data(json)) }

func entryJSON(_ n: Int, state: String = "review", waitingFor: String? = nil, returned: Bool = false, finished: Double? = nil,
               failureID: String? = nil, overrulable: Bool = false, reason: String? = nil) -> JSON {
    ["id": "20261223T100000Z-" + String(repeating: "0", count: 8 - String(n).count) + String(n),
     "state": state, "runbook": "label-issue", "title": text("Task \(n)"), "ingested_at": iso(-3600 + Double(n)),
     "finished_at": finished.map(iso) ?? NSNull(), "failure_id": failureID ?? NSNull(), "overrulable": overrulable,
     "cancel_requested": false, "returned": returned, "waiting_for": waitingFor ?? NSNull(), "why": NSNull(),
     "last_reason": reason ?? NSNull(), "attempts": 1, "max_attempts": 1]
}

func ledgerJSON(_ entries: [JSON] = [], omitted: [String: Int] = [:], unreadable: Int = 0, changed: String = "1", error: String? = nil) -> JSON {
    ["schema": 1, "nagent": "v0.20.0", "at": iso(0), "changed": changed, "counts": [:] as JSON, "unreadable": unreadable,
     "omitted": omitted, "entries": entries, "runbook_error": error.map { text($0, "error") } ?? NSNull()]
}

func ledger(_ json: JSON = ledgerJSON()) -> LedgerList { try! decodeAnswer(LedgerList.self, from: data(json)) }

func eventJSON(_ name: String, _ offset: Double, id: String? = nil, _ fields: JSON = [:]) -> JSON {
    ["id": id ?? "\(name)@\(offset)", "at": iso(offset), "event": name].merging(fields) { $1 }
}

func eventList(_ events: [JSON] = [], truncated: Bool = false, days: [(String, String)] = []) -> EventList {
    try! decodeAnswer(EventList.self, from: data([
        "schema": 1, "nagent": "v0.20.0", "at": iso(0), "truncated": truncated, "events": events,
        "days": days.map { ["date": $0.0, "record": $0.1, "returned": true] as JSON },
    ] as JSON))
}

func event(_ name: String, _ offset: Double, id: String? = nil, _ fields: JSON = [:]) -> Event {
    eventList([eventJSON(name, offset, id: id, fields)]).events[0]
}

func acknowledgements(baseline: Double = -40 * day) -> Acknowledgements {
    Acknowledgements(storedBaseline: t0.addingTimeInterval(baseline), storedEvents: nil, now: t0)
}

func input(_ o: JSON? = overviewJSON(), ledger l: JSON? = ledgerJSON(), missed: AssessmentInput.Missed = .init(),
           before: Bool = false, acks: Acknowledgements = acknowledgements()) -> AssessmentInput {
    AssessmentInput(overview: o.map { .current(overview($0)) } ?? .none(.timedOut), notRespondingBefore: before,
                    ledger: .init(list: l.map { ledger($0) }), missed: missed, acknowledgements: acks, now: t0)
}
