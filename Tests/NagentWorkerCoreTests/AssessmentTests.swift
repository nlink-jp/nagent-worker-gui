import Foundation
import Testing
@testable import NagentWorkerCore

/// The tables of detailed design §4, one case per row.
struct AssessmentTests {
    // MARK: - §4.1

    struct WorkerRow: Sendable {
        let process: String, responding: Bool, desired: String?, before: Bool
        let state: AppState, stopped: StoppedReason?
        init(_ process: String, _ responding: Bool, _ desired: String?, _ state: AppState, _ stopped: StoppedReason? = nil, before: Bool = false) {
            (self.process, self.responding, self.desired, self.state, self.stopped, self.before) = (process, responding, desired, state, stopped, before)
        }
    }

    @Test(arguments: [
        WorkerRow("running", true, "running", .normal),
        WorkerRow("starting", false, "running", .partlyUnreadable),
        WorkerRow("running", true, "paused", .stopped, .paused),
        WorkerRow("starting", false, "paused", .partlyUnreadable, .paused),
        WorkerRow("running", true, "stopped", .stopped, .stopping),
        WorkerRow("not_responding", false, "running", .problem),
        WorkerRow("not_responding", false, "paused", .problem),
        WorkerRow("not_responding", false, "stopped", .problem),
        WorkerRow("not_running", false, "running", .problem),
        WorkerRow("not_running", false, "paused", .stopped, .paused),
        WorkerRow("not_running", false, "stopped", .stopped, .stopped),
        WorkerRow("stopped", false, "stopped", .stopped, .stopped),
        WorkerRow("stopped", false, "running", .stopped, .stopped),
        WorkerRow("not_registered", false, "running", .stopped, .notRegistered),
        WorkerRow("not_registered", false, "stopped", .stopped, .notRegistered),
        WorkerRow("by_hand", true, "running", .normal),
        WorkerRow("by_hand", true, "paused", .stopped, .paused),
        WorkerRow("by_hand", true, "stopped", .stopped, .stopping),
        WorkerRow("by_hand", false, "running", .partlyUnreadable),
        WorkerRow("by_hand", false, "running", .problem, before: true),
        WorkerRow("unknown", false, "running", .partlyUnreadable),
        WorkerRow("a_new_word", true, "running", .partlyUnreadable),
        WorkerRow("running", true, "a_new_word", .partlyUnreadable),
        WorkerRow("not_running", false, nil, .problem),
    ])
    func workerState(_ row: WorkerRow) {
        let a = assess(input(overviewJSON(process: row.process, responding: row.responding, desired: row.desired), before: row.before))
        #expect(a.state == row.state)
        #expect(a.stopped == row.stopped)
        #expect(a.workerDown == (row.state == .problem && row.desired == "running"))
    }

    // MARK: - §4.2

    @Test func levelsDecideWhereAConditionGoes() {
        let a = assess(input(overviewJSON(conditions: [
            condition("limit_reached", "problem", subject: ["kind": "limit", "name": "runs"]),
            condition("restart_needed", "waiting"),
            condition("evaluating", "info"),
            condition("something_new", "a_new_level"),
        ])))
        #expect(a.problems.map(\.id) == ["condition:limit_reached:limit:runs", "condition:something_new::"])
        #expect(a.waiting.map(\.id) == ["condition:restart_needed::"])
        #expect(a.waitingCount == 1)
        #expect(a.notes.count == 1)
        #expect(!a.workerDown)
    }

    @Test func conditionsOfOneNameKeepIdsApart() {
        let a = assess(input(overviewJSON(conditions: [condition("x", "problem"), condition("x", "problem")])))
        #expect(Set(a.problems.map(\.id)).count == 2)
    }

    @Test func entriesNotEvaluatedAreNotCountedTwice() {
        let both = [condition("entries_not_evaluated", "waiting", values: ["count": 1])]
        let list = ledgerJSON([entryJSON(1, waitingFor: "operator")])
        let known = assess(input(overviewJSON(conditions: both, counts: ["review": 1]), ledger: list))
        #expect(known.waiting.map(\.id) == ["task:20261223T100000Z-00000001"])
        #expect(known.waitingCount == 1)
        let unknown = assess(input(overviewJSON(conditions: both, counts: ["review": 1], operatorCount: .some(.none)), ledger: nil))
        #expect(unknown.waiting.count == 1)
        #expect(unknown.waitingCount == nil)
    }

    @Test(arguments: [("running", true), ("by_hand", true)])
    func aWorkerThatAnswersWithoutConditionsNeedsARestart(_ process: String, _ responding: Bool) {
        let a = assess(input(overviewJSON(process: process, responding: responding, known: false)))
        #expect(a.state == .partlyUnreadable)
        #expect(a.partial == [.workerOutdated])
    }

    @Test func aStoppedWorkerOnlyNotesThatConditionsAreNotKnown() {
        let a = assess(input(overviewJSON(process: "stopped", desired: "stopped")))
        #expect(a.partial == [])
        #expect(a.notes == [.conditionsNotKnown])
        #expect(a.waitingCount == nil, "runbooks to confirm are not known")
    }

    @Test func aSetOnDiskThatDoesNotLoadIsAProblem() {
        let broken = ledgerJSON(error: "bad")
        #expect(assess(input(ledger: broken)).problems.map(\.id) == ["set-on-disk"])
        let none = assess(input(overviewJSON(conditions: [condition("no_runbook_set", "info")]), ledger: broken))
        #expect(none.problems.isEmpty)
        #expect(none.nothingToRun)
        let stopped = assess(input(overviewJSON(process: "stopped", desired: "stopped"), ledger: broken))
        #expect(stopped.problems.isEmpty)
        #expect(stopped.notes.contains(.runbookSetNotLoaded(ForeignText(untrusted: "bad", from: "error"))))
    }

    @Test func truncatedConditionsAreNotTheWhole() {
        let a = assess(input(overviewJSON(truncated: true)))
        #expect(a.state == .partlyUnreadable)
        #expect(a.waitingCount == nil)
        let b = assess(input(overviewJSON(truncated: true, conditions: [condition("x", "problem")])))
        #expect(b.state == .problem)
    }

    // MARK: - §4.3

    let failed = entryJSON(3, state: "failed", finished: -50, failureID: "f3")

    @Test func aFailureStaysUntilAcknowledged() {
        let o = overviewJSON(counts: ["failed": 1])
        var acks = acknowledgements()
        let a = assess(input(o, ledger: ledgerJSON([failed]), acks: acks))
        #expect(a.state == .problem)
        #expect(a.problems.map(\.id) == ["failure:f3"])
        #expect(a.recoverable.isEmpty)
        acks.acknowledge(a.problems.compactMap(\.past), now: t0)
        let b = assess(input(o, ledger: ledgerJSON([failed]), acks: acks))
        #expect(b.state == .normal)
        #expect(b.recoverable.map(\.failureID) == ["f3"], "it can still be retried")
        let again = entryJSON(3, state: "failed", finished: -10, failureID: "f3b")
        #expect(assess(input(o, ledger: ledgerJSON([again]), acks: acks)).state == .problem, "another failure after a retry")
    }

    @Test func aFailureBeforeTheAppIsNotAProblem() {
        let l = ledgerJSON([failed])
        #expect(assess(input(ledger: l, acks: acknowledgements(baseline: -50))).state == .problem)
        #expect(assess(input(ledger: l, acks: acknowledgements(baseline: -49))).state == .normal)
    }

    @Test func entriesThatCannotBeReadAreSaid() {
        #expect(assess(input(ledger: ledgerJSON(unreadable: 2))).partial == [.entriesUnreadable(2)])
        #expect(assess(input(overviewJSON(unreadable: 1))).partial == [.entriesUnreadable(1)])
    }

    @Test func failuresLeftOutAreReadInFull() {
        var i = input(ledger: ledgerJSON([failed], omitted: ["failed": 1]))
        #expect(assess(i).partial == [.failuresNotListed])
        i.ledger.failed = ledger(ledgerJSON([failed, entryJSON(4, state: "failed", finished: -40, failureID: "f4")]))
        let a = assess(i)
        #expect(a.partial.isEmpty)
        #expect(a.problems.map(\.id) == ["failure:f4", "failure:f3"])
        i.ledger.failed = ledger(ledgerJSON([failed], changed: "0"))
        #expect(assess(i).partial == [.failuresNotListed], "a list of another moment")
    }

    @Test func withoutAListTheCountsTell() {
        #expect(assess(input(ledger: nil)).state == .normal, "no failure at all")
        #expect(assess(input(overviewJSON(counts: ["failed": 1]), ledger: nil)).partial == [.ledgerNotRead(nil)])
        #expect(assess(input(overviewJSON(counted: "0"), ledger: nil)).partial == [.ledgerNotRead(nil)], "counts of another moment")
        #expect(assess(input(overviewJSON(ledger: false), ledger: nil)).state == .partlyUnreadable)
        var stale = input(overviewJSON(counts: ["failed": 1], changed: "2", counted: "2"))
        stale.ledger.failure = .timedOut
        #expect(assess(stale).partial == [.ledgerNotRead(.timedOut)])
        stale.ledger.failure = nil
        stale.ledger.refreshing = true
        #expect(assess(stale).partial.isEmpty, "a newer list is on its way")
        stale.ledger.list = nil
        #expect(assess(stale).partial == [.ledgerNotRead(nil)], "there was no list yet")
    }

    // MARK: - §4.4

    @Test(arguments: [
        ("not_running", true), ("ledger_full", true), ("ledger_error", true), ("input_missing", true), ("input_invalid", true),
        ("input_undeclared", true), ("input_too_large", true), ("a_new_reason", true), (nil, true),
        ("unconfirmed", false), ("model_set_held", false), ("asleep", false), ("stopped", false),
        ("previous_running", false), ("clock_changed", false), ("no_such_time", false),
    ] as [(String?, Bool)])
    func missedByReason(_ reason: String?, _ isProblem: Bool) {
        let e = event("trigger.missed", -100, ["reason": reason ?? NSNull(), "schedule": "s", "count": 5])
        let a = assess(input(missed: .init(events: [e])))
        #expect(a.problems.count == (isProblem ? 1 : 0))
        #expect(a.state == (isProblem ? .problem : .normal))
    }

    @Test func aMissedScheduleLeavesAfter30Days() {
        func state(_ offset: Double) -> AppState {
            assess(input(missed: .init(events: [event("trigger.missed", offset, ["reason": "not_running"])]))).state
        }
        #expect(state(-30 * day) == .problem)
        #expect(state(-30 * day - 1) == .normal)
    }

    @Test func whatIsNotReadYetIsSaid() {
        #expect(assess(input(missed: .init(daysLeft: 3))).partial == [.readingEarlierRecords(daysLeft: 3)])
        #expect(assess(input(missed: .init(daysLeft: 3, failure: .timedOut))).partial == [.eventsNotRead(.timedOut)])
        #expect(assess(input(missed: .init(daysTooLong: 1))).partial == [.dayTooLong])
        let a = assess(input(missed: .init(daysWithoutRecord: 2)))
        #expect(a.state == .normal)
        #expect(a.notes == [.recordMissing(days: 2)])
    }

    // MARK: - §4.5

    @Test func countsDecisions() {
        let unconfirmed = condition("runbook_unconfirmed", "waiting", subject: ["kind": "runbook", "name": "r"])
        let a = assess(input(overviewJSON(conditions: [unconfirmed, condition("restart_needed", "waiting")], counts: ["review": 2]),
                             ledger: ledgerJSON([entryJSON(1, waitingFor: "operator"), entryJSON(2, waitingFor: "operator", returned: true)])))
        #expect(a.waitingCount == 4)
        #expect(a.waiting.count == 4)
    }

    @Test func evaluatorsAreNotTheOperator() {
        let a = assess(input(overviewJSON(counts: ["review": 1], operatorCount: 0), ledger: ledgerJSON([entryJSON(1, waitingFor: "evaluator")])))
        #expect(a.waitingCount == 0)
        #expect(a.waiting.isEmpty)
    }

    @Test func tasksAreCountedFromTheListWhenTheWorkerIsSilent() {
        let one = ledgerJSON([entryJSON(1, waitingFor: "operator")])
        let silent = overviewJSON(process: "not_registered", counts: ["review": 1])
        #expect(assess(input(silent, ledger: one)).waitingCount == 1)
        let unknown = assess(input(silent, ledger: ledgerJSON([entryJSON(1)], error: "bad")))
        #expect(unknown.waitingCount == nil)
        #expect(unknown.partial == [.waitingNotKnown])
        #expect(assess(input(silent, ledger: ledgerJSON([entryJSON(1, waitingFor: "operator")], changed: "0"))).waitingCount == nil)
        #expect(assess(input(overviewJSON(process: "not_registered"), ledger: ledgerJSON(error: "bad"))).waitingCount == 0)
    }

    @Test func aNumberThatDiffersFromTheListIsExplained() {
        let o = overviewJSON(counts: ["review": 2])
        let a = assess(input(o, ledger: ledgerJSON([entryJSON(1, waitingFor: "operator")])))
        #expect(a.waitingCount == 2)
        #expect(a.notes == [.setsMayDiffer])
        var i = input(o, ledger: ledgerJSON([entryJSON(1, waitingFor: "operator")], changed: "0"))
        i.ledger.refreshing = true
        #expect(assess(i).notes == [.listBeingReread])
    }

    // MARK: - §4.6

    @Test func theOrderOfStates() {
        let run: JSON = ["run_id": "20261223T100000Z-00000001", "runbook": "r", "kind": "task"]
        let problem = [condition("x", "problem")]
        let missed = AssessmentInput.Missed(events: [event("trigger.missed", -9, ["reason": "not_running"])])
        let unreadable = assess(input(nil, missed: missed))
        #expect(unreadable.state == .unreadable)
        #expect(unreadable.failure == .timedOut)
        #expect(unreadable.problems.count == 1, "what is not acknowledged stays")
        #expect(unreadable.waitingCount == nil)
        #expect(assess(input(overviewJSON(truncated: true, conditions: problem))).state == .problem)
        #expect(assess(input(overviewJSON(desired: "paused", truncated: true))).state == .partlyUnreadable)
        #expect(assess(input(overviewJSON(desired: "paused", running: run))).state == .stopped)
        #expect(assess(input(overviewJSON(running: run))).state == .running)
        #expect(assess(input()).state == .normal)
        var aged = input()
        aged.overview = .aged
        #expect(assess(aged).state == .unreadable)
    }

    /// Success criterion 4: whatever is missing, nothing looks normal.
    @Test func neverLooksNormalWhenSomethingIsMissing() {
        let run: JSON = ["run_id": "20261223T100000Z-00000001", "runbook": "r", "kind": "task"]
        var checked = 0
        for overviewKind in 0..<7 {
            for ledgerKind in 0..<6 {
                for missedKind in 0..<4 {
                    for running in [false, true] {
                        for failures in [0, 1] {
                            func o(process: String = "running", responding: Bool? = nil, known: Bool? = nil, truncated: Bool = false, unreadable: Int = 0) -> JSON {
                                overviewJSON(process: process, responding: responding, known: known, truncated: truncated,
                                             running: running ? run : nil, counts: ["failed": failures, "review": 1], operatorCount: .some(0), unreadable: unreadable)
                            }
                            let overviews: [JSON?] = [o(), nil, o(known: false), o(truncated: true), o(process: "starting", responding: false),
                                                      o(process: "unknown", responding: false), o(unreadable: 1)]
                            var i = input(overviews[overviewKind], ledger: nil)
                            // The entry under review waits for an evaluator; a failure there is acknowledged.
                            let entries = [entryJSON(1, waitingFor: "evaluator")]
                                + (failures == 1 ? [entryJSON(2, state: "failed", finished: -41 * day, failureID: "old")] : [])
                            switch ledgerKind {
                            case 0: i.ledger.list = ledger(ledgerJSON(entries))
                            case 1: break
                            case 2: i.ledger.failure = .timedOut
                            case 3: i.ledger.list = ledger(ledgerJSON(entries, changed: "0")); i.ledger.failure = .timedOut
                            case 4: i.ledger.list = ledger(ledgerJSON(entries, unreadable: 1))
                            default: i.ledger.list = ledger(ledgerJSON(entries, omitted: ["failed": 1]))
                            }
                            i.missed = [.init(), .init(daysLeft: 1), .init(failure: .timedOut), .init(daysTooLong: 1)][missedKind]
                            let whole = overviewKind == 0 && missedKind == 0
                                && (ledgerKind == 0 || (failures == 0 && (1...3).contains(ledgerKind)))
                            let state = assess(i).state
                            #expect((state == .normal || state == .running) == whole,
                                    "overview \(overviewKind), ledger \(ledgerKind), missed \(missedKind), failures \(failures): \(state)")
                            checked += 1
                        }
                    }
                }
            }
        }
        #expect(checked == 672)
    }

    /// The number in the menu bar never stands without a word on where the
    /// tasks are.
    @Test func waitingTasksThatCannotBeListedAreNotNormal() {
        let o = overviewJSON(counts: ["review": 1])
        for failure in [nil, NagentFailure.timedOut] {
            var i = input(o, ledger: nil)
            i.ledger.failure = failure
            let a = assess(i)
            #expect(a.state == .partlyUnreadable && a.partial == [.ledgerNotRead(failure)] && a.waitingCount == 1)
        }
        let broken = assess(input(o, ledger: ledgerJSON([entryJSON(1)], error: "bad")))
        #expect(broken.state == .problem && broken.notes.contains(.tasksNotListed(1)))
    }

    // MARK: - §4.7

    @Test func groupsPastEventsOfOneKind() {
        let missed = [event("trigger.missed", -10, id: "a", ["reason": "not_running", "schedule": "s"]),
                      event("trigger.missed", -30, id: "b", ["reason": "not_running", "schedule": "s"]),
                      event("trigger.missed", -20, id: "c", ["reason": "ledger_full", "schedule": "s"])]
        let a = assess(input(overviewJSON(process: "not_responding"), ledger: ledgerJSON([failed]), missed: .init(events: missed)))
        #expect(a.problems.map(\.id) == ["worker", "missed:a", "missed:c", "missed:b", "failure:f3"])
        let groups = grouped(a.problems)
        #expect(groups.map { $0.items.count } == [1, 2, 1, 1])
        #expect(groups[1].past.map(\.id) == ["missed:a", "missed:b"])
    }
}

struct AcknowledgementTests {
    let past = PastEvent(missed: event("trigger.missed", -100, id: "a"))!

    @Test func marksOnlyWhatWasListed() {
        var acks = acknowledgements()
        #expect(acks.isOpen(past))
        acks.acknowledge([past], now: t0)
        #expect(!acks.isOpen(past))
        #expect(acks.isOpen(PastEvent(missed: event("trigger.missed", -90, id: "b"))!))
        let stored = Acknowledgements(storedBaseline: acks.baseline, storedEvents: acks.stored, now: t0)
        #expect(stored == acks)
    }

    @Test func dropsAnEventAfter100Days() {
        var acks = acknowledgements(baseline: -200 * day)
        acks.acknowledge([past], now: t0)
        func later(_ s: Double) -> Int {
            Acknowledgements(storedBaseline: acks.baseline, storedEvents: acks.stored, now: past.at.addingTimeInterval(s)).events.count
        }
        #expect(later(100 * day) == 1)
        #expect(later(100 * day + 1) == 0)
    }

    @Test func repairsWhatWasStored() {
        #expect(Acknowledgements(storedBaseline: nil, storedEvents: nil, now: t0).baseline == t0)
        #expect(Acknowledgements(storedBaseline: t0.addingTimeInterval(1), storedEvents: nil, now: t0).baseline == t0)
        #expect(Acknowledgements(storedBaseline: t0, storedEvents: Data("?".utf8), now: t0).events.isEmpty)
    }

    @Test func aBaselineCountsItsOwnMoment() {
        #expect(acknowledgements(baseline: -100).isOpen(past))
        #expect(!acknowledgements(baseline: -99).isOpen(past))
    }
}

/// Every kind nagent v0.20.0 can report that asks for something
/// (its worker-json.ja.md), one at a time.
struct EveryConditionTests {
    static let problems = ["breaker_tripped", "breaker_unreadable", "confirmations_unreadable", "runbook_held", "runbook_never_starts",
                           "limit_reached", "count_unreadable", "set_not_in_use", "reload_failed", "schedule_not_kept",
                           "schedule_state_not_saved", "clock_behind", "desired_unreadable", "binary_missing",
                           "configuration_not_loaded", "evaluation_held", "evaluation_not_started", "inputs_undone", "ledger_unreadable"]

    func assessed(_ code: String, _ level: String) -> Assessment {
        let o = overview(overviewJSON(conditions: [condition(code, level)]))
        return assess(AssessmentInput(overview: .current(o), ledger: .init(list: ledger(ledgerJSON([]))), missed: .init(),
                                      acknowledgements: acknowledgements(), now: o.at.date))
    }

    @Test(arguments: problems) func aProblemIsShown(_ code: String) {
        let a = assessed(code, "problem")
        #expect(a.state == .problem)
        #expect(a.problems.count == 1)
    }

    @Test(arguments: ["runbook_unconfirmed", "restart_needed"]) func aDecisionIsCounted(_ code: String) {
        #expect(assessed(code, "waiting").waitingCount == 1)
    }
}
