import Foundation
import Testing
@testable import NagentWorkerCore

private let print64 = String(repeating: "ab", count: 32)

private func detailJSON(_ change: (inout JSON) -> Void = { _ in }) -> JSON {
    var e = entryJSON(1, waitingFor: "operator")
    e["key"] = text("k")
    e["body"] = text("Body")
    e["inputs"] = [:] as JSON
    e["history"] = [["at": iso(-10), "from": NSNull(), "to": "review", "reason": "discovered"] as JSON]
    e["evaluations"] = [] as [Any]
    e["unreadable"] = [] as [Any]
    e["runbook_now"] = ["fingerprint": print64, "confirmed": true, "enabled": true, "model_set": "default",
                        "models": [["use": "main", "kind": "openai", "model": "m"] as JSON], "text": text("Do it", "runbook")] as JSON
    e["runbook_error"] = NSNull()
    change(&e)
    return e
}

private func entry(_ change: (inout JSON) -> Void = { _ in }) -> EntryDetail.Entry {
    try! decodeAnswer(EntryDetail.self, from: data(["schema": 1, "nagent": "v0.20.0", "at": iso(0), "entry": detailJSON(change)] as JSON)).entry
}

private func setRunbook(_ key: String, _ value: Any) -> (inout JSON) -> Void {
    { e in
        var r = e["runbook_now"] as! JSON
        r[key] = value
        e["runbook_now"] = r
    }
}

struct ActionTests {
    let id = "20261223T100000Z-00000001"

    @Test func whatIsSent() {
        #expect(NagentOperation(.approve, on: entry())?.arguments == ["worker", "ledger", "approve", id, "--expect", print64])
        #expect(NagentOperation(.reject, on: entry())?.arguments == ["worker", "ledger", "reject", id])
        #expect(NagentOperation(.cancel, on: entry())?.arguments == ["worker", "ledger", "cancel", id])
        let rejected = entry { $0["state"] = "rejected"; $0["waiting_for"] = NSNull(); $0["overrulable"] = true }
        #expect(NagentOperation(.overrule, on: rejected)?.arguments == ["worker", "ledger", "approve", id, "--overrule", "--expect", print64])
        let failed = entry { $0["state"] = "failed"; $0["waiting_for"] = NSNull(); $0["failure_id"] = "f" }
        #expect(NagentOperation(.retry, on: failed)?.arguments == ["worker", "ledger", "retry", id])
        #expect(NagentOperation(.pause, on: overview())?.arguments == ["worker", "pause"])
        #expect(NagentOperation(.resume, on: overview(overviewJSON(desired: "paused")))?.arguments == ["worker", "resume"])
    }

    @Test func whatIsOffered() {
        func offered(_ state: String, _ change: @escaping (inout JSON) -> Void = { _ in }) -> [Action] {
            actions(for: entry { $0["state"] = state; $0["waiting_for"] = NSNull(); change(&$0) }.summary)
        }
        #expect(offered("review") { $0["waiting_for"] = "operator" } == [.approve, .reject, .cancel])
        #expect(offered("review") { $0["waiting_for"] = "evaluator" } == [.reject, .cancel])
        #expect(offered("queued") == [.cancel])
        #expect(offered("running") == [.cancel])
        #expect(offered("running") { $0["cancel_requested"] = true } == [])
        #expect(offered("done") == [])
        #expect(offered("failed") { $0["failure_id"] = "f" } == [.retry])
        #expect(offered("rejected") { $0["overrulable"] = true } == [.overrule])
        #expect(offered("done") { $0["waiting_for"] = "operator" } == [])
    }

    @Test func pauseOrResume() {
        func offered(_ process: String, _ desired: String?, _ conditions: [JSON] = []) -> [Action] {
            workerActions(overview(overviewJSON(process: process, desired: desired, conditions: conditions)))
        }
        #expect(offered("running", "running") == [.pause])
        #expect(offered("not_running", "running") == [.pause])
        #expect(offered("stopped", "running") == [])
        for desired in ["paused", "stopped", nil] { #expect(offered("running", desired) == [.resume]) }
        for code in ["breaker_tripped", "breaker_unreadable"] { #expect(offered("running", "running", [condition(code, "problem")]) == [.resume, .pause]) }
        #expect(offered("running", "a_new_word") == [])
        for desired in ["running", "paused", nil] { #expect(offered("not_registered", desired) == []) }
        #expect(NagentOperation(.resume, on: overview()) == nil)
        #expect(NagentOperation(.approve, on: overview()) == nil)
    }

    /// Each thing an approval needs, missing one at a time.
    @Test func anApprovalNeedsAllToHaveBeenSeen() {
        #expect(approvalBlocks(entry()).isEmpty)
        let cases: [(ApprovalBlock, (inout JSON) -> Void)] = [
            (.unseen(["body"]), { $0["body"] = NSNull() }),
            (.unseen(["inputs"]), { $0["inputs"] = NSNull() }),
            (.unseen(["evaluations"]), { $0["evaluations"] = NSNull() }),
            (.unseen(["body"]), { $0["unreadable"] = ["body"]; $0["body"] = NSNull() }),
            (.unseen(["eval.jsonl"]), { $0["unreadable"] = ["eval.jsonl"] }),
            (.unseen(["models"]), setRunbook("models", NSNull())),
            (.unseen(["runbook text"]), setRunbook("text", NSNull())),
            (.unseen(["fingerprint"]), setRunbook("fingerprint", NSNull())),
            (.unexpectedForm, setRunbook("fingerprint", "abc")),
            (.unexpectedForm, setRunbook("fingerprint", print64.uppercased())),
            (.unconfirmed, setRunbook("confirmed", false)),
            (.unconfirmed, setRunbook("confirmed", NSNull())),
            (.disabled, setRunbook("enabled", false)),
            (.disabled, setRunbook("enabled", NSNull())),
            (.runbookGone, { $0["runbook_now"] = NSNull() }),
            (.runbookSet(ForeignText(untrusted: "bad", from: "error")), { $0["runbook_error"] = text("bad", "error") }),
            (.unexpectedForm, { $0["id"] = "--overrule" }),
        ]
        for (block, change) in cases {
            #expect(approvalBlocks(entry(change)) == [block], "\(block)")
            #expect(NagentOperation(.approve, on: entry(change)) == nil, "\(block)")
        }
        #expect(NagentOperation(.reject, on: entry { $0["id"] = "--x" }) == nil)
        #expect(NagentOperation(.reject, on: entry { $0["body"] = NSNull() }) != nil, "a refusal lets nothing run")
    }

    @Test func aChangeAfterItWasSeenIsNoticed() {
        let seen = SeenEntry(entry())
        #expect(seen == SeenEntry(entry()))
        let changes: [(String, (inout JSON) -> Void)] = [
            ("state", { $0["state"] = "queued" }),
            ("history", { $0["history"] = ($0["history"] as! [Any]) + [["at": iso(-1), "from": "queued", "to": "review", "reason": "x"] as JSON] }),
            ("evaluations", { $0["evaluations"] = [["by": "intake/scope", "verdict": "rejected"] as JSON] }),
            ("failure_id", { $0["failure_id"] = "f" }),
            ("fingerprint", setRunbook("fingerprint", String(repeating: "cd", count: 32))),
            ("confirmed", setRunbook("confirmed", false)),
            ("enabled", setRunbook("enabled", false)),
            ("models", setRunbook("models", [["use": "main", "kind": "openai", "model": "another"] as JSON])),
        ]
        for (name, change) in changes { #expect(SeenEntry(entry(change)) != seen, "\(name)") }
    }

    @Test func aBreakerThatWasNotSeenIsNoticed() {
        func worker(_ desired: String, _ conditions: [JSON]) -> SeenWorker { SeenWorker(overview(overviewJSON(desired: desired, conditions: conditions))) }
        func breaker(_ reason: String) -> JSON {
            condition("breaker_tripped", "problem", subject: ["kind": "runbook", "name": "r"], values: ["failures": [["at": iso(-5), "reason": reason] as JSON]])
        }
        let seen = worker("paused", [breaker("exit_1")])
        #expect(seen == worker("paused", [breaker("exit_1"), condition("limit_reached", "problem")]))
        #expect(seen != worker("running", [breaker("exit_1")]))
        #expect(seen != worker("paused", []))
        #expect(seen != worker("paused", [breaker("time_limit")]))
        #expect(seen != worker("paused", [breaker("exit_1"), breaker("exit_1")]))
    }

    @Test func howAnswersRead() {
        func exit(_ code: Int32, _ out: String = "", _ err: String = "") -> ProcessOutcome {
            .exited(code: code, output: Data(out.utf8), errorOutput: Data(err.utf8))
        }
        let no = ForeignText(untrusted: "no", from: "error")
        #expect(ActionAnswer(.approve, exit(0, "ok\n")) == .accepted(ForeignText(untrusted: "ok", from: "nagent")))
        #expect(ActionAnswer(.pause, exit(0)) == .accepted(nil))
        for action in [Action.approve, .overrule] { #expect(ActionAnswer(action, exit(3, "", "no")) == .runbookChanged) }
        for action in [Action.reject, .cancel, .retry] { #expect(ActionAnswer(action, exit(3, "", "no")) == .refused(no)) }
        #expect(ActionAnswer(.approve, exit(1, "", "no")) == .refused(no))
        for action in [Action.pause, .resume] { #expect(ActionAnswer(action, exit(1, "", "no")) == .maybePartly(no)) }
        for action in Action.allCases {
            for outcome in [ProcessOutcome.timedOut, .signalled(9), .tooLarge] { #expect(ActionAnswer(action, outcome) == .unknown) }
            #expect(ActionAnswer(action, .notStarted("x")) == .notSent)
        }
    }

    @Test func invisibleCharactersOfAllThatReachesTheModel() {
        let v = "葛\u{E0100}"
        #expect(invisibleCount(entry()) == 0)
        let all = entry {
            $0["title"] = text(v)
            $0["body"] = text(v + v)
            $0["inputs"] = ["a": text(v), "b": text(v)] as JSON
            setRunbook("text", text(v, "runbook"))(&$0)
        }
        #expect(invisibleCount(all) == 6)
        #expect(invisibleCount(entry { $0["found_by"] = text(v); $0["key"] = text(v) }) == 2)
    }
}

/// Holds the notifier: `#expect` takes no mutating call.
private final class Notified {
    var n = Notifier(stored: nil)
    func plan(_ tasks: Set<String>? = nil, _ runbooks: Set<String>? = nil, worker: NoticeMaterial.Worker? = nil, on: Bool = true, at: Double) -> [Notice] {
        n.plan(NoticeMaterial(approvals: tasks, runbooks: runbooks, worker: worker), enabled: on, now: t0.addingTimeInterval(at), awake: at)
    }
}

struct NotifierTests {
    private let b = Notified()

    @Test func newOnesAreToldOnce() {
        #expect(b.plan(["a"], at: 0) == [Notice(kind: .approvals, count: 1)])
        #expect(b.plan(["a"], at: 5000) == [])
        #expect(b.plan([], at: 5001) == [])
        #expect(b.plan(["a"], at: 5002) == [Notice(kind: .approvals, count: 1)], "gone and back")
    }

    @Test func theSameKindWaitsTenMinutes() {
        #expect(b.plan(["a"], at: 0).count == 1)
        #expect(b.plan(["a", "b"], at: 10) == [])
        #expect(b.plan(["a", "b"], ["r"], at: 20) == [Notice(kind: .runbooks, count: 1)], "another kind does not wait")
        #expect(b.plan(["a", "b", "c"], at: 599) == [])
        #expect(b.plan(["a", "b", "c"], at: 600) == [Notice(kind: .approvals, count: 3)])
        #expect(b.plan(["a", "b", "c", "d"], at: 700) == [])
        #expect(b.plan(["a", "b", "c"], at: 1300) == [], "what went in between is not told")
    }

    @Test func whatCannotBeReadConcludesNothing() {
        #expect(b.plan(["a"], ["r"], at: 0).count == 2)
        #expect(b.plan(nil, nil, at: 1000) == [])
        #expect(b.plan(["a"], ["r"], at: 2000) == [])
    }

    @Test func aWorkerThatStaysDown() {
        #expect(b.plan(worker: .down, at: 0) == [])
        #expect(b.plan(worker: .down, at: 59) == [])
        #expect(b.plan(worker: .down, at: 60) == [Notice(kind: .workerDown, count: 1)])
        #expect(b.plan(worker: .down, at: 5000) == [])
        #expect(b.plan(worker: .answering, at: 5001) == [])
        #expect(b.plan(worker: .answering, at: 5061) == [])
        #expect(b.plan(worker: .down, at: 5062) == [])
        #expect(b.plan(worker: .down, at: 5122).count == 1)
    }

    @Test func aWorkerThatKeepsCrashing() {
        var told: [Double] = []
        for t in stride(from: 0.0, to: 300, by: 3) {
            let worker: NoticeMaterial.Worker = Int(t) % 12 < 6 ? .down : Int(t) % 12 < 9 ? .neither : .answering
            if !b.plan(worker: worker, at: t).isEmpty { told.append(t) }
        }
        #expect(told == [60])
    }

    @Test func anUpgradeIsNotTold() {
        #expect(b.plan(worker: .down, at: 0) == [])
        for t in stride(from: 3.0, to: 200, by: 3) { #expect(b.plan(worker: .answering, at: t) == []) }
        #expect(b.plan(worker: .down, at: 201) == [])
    }

    @Test func whileSwitchedOffNothingGathers() {
        #expect(b.plan(["a"], ["r"], worker: .down, on: false, at: 0) == [])
        #expect(b.plan(["a"], ["r"], worker: .down, on: false, at: 60) == [])
        #expect(b.plan(["a"], ["r"], worker: .down, at: 61) == [])
        #expect(b.plan(["a", "b"], at: 62).count == 1, "the first new one does not wait")
    }

    @Test func aRestartDoesNotRepeat() {
        _ = b.plan(["a"], worker: .down, at: 0)
        _ = b.plan(["a"], worker: .down, at: 60)
        b.n = Notifier(stored: b.n.stored)
        #expect(b.plan(["a"], worker: .down, at: 100) == [])
        #expect(b.plan(["a"], worker: .down, at: 200) == [])
        b.n = Notifier(stored: Data("{".utf8))
        #expect(b.plan(["a"], at: 300).count == 1)
    }

    @Test func aClockSetBackDoesNotSilence() {
        #expect(b.plan(["a"], at: 10000).count == 1)
        #expect(b.plan(["a", "b"], at: 0).count == 1)
    }

    @Test func materialOfAnAssessment() {
        func m(_ o: JSON, _ l: JSON? = ledgerJSON()) -> NoticeMaterial {
            let i = input(o, ledger: l)
            return NoticeMaterial(i, assess(i))
        }
        let list = ledgerJSON([entryJSON(1, waitingFor: "operator"), entryJSON(2, waitingFor: "evaluator"), entryJSON(3, waitingFor: "operator", returned: true)])
        #expect(m(overviewJSON(), list).approvals?.count == 2)
        #expect(m(overviewJSON(changed: "2"), list).approvals == nil, "the list is out of date")
        #expect(m(overviewJSON(), nil).approvals == nil)
        #expect(m(overviewJSON(), ledgerJSON([entryJSON(1)], error: "bad")).approvals == nil, "nobody is named without the set")
        #expect(m(overviewJSON(process: "not_responding", desired: "paused")).worker == .neither)
        let unconfirmed = condition("runbook_unconfirmed", "waiting", subject: ["kind": "runbook", "name": "r"])
        #expect(m(overviewJSON(conditions: [unconfirmed])).runbooks == ["r"])
        #expect(m(overviewJSON(known: false)).runbooks == nil)
        #expect(m(overviewJSON(truncated: true)).runbooksCut)
        #expect(m(overviewJSON()).worker == .answering)
        #expect(m(overviewJSON(desired: "paused")).worker == .answering)
        #expect(m(overviewJSON(process: "starting")).worker == .neither)
        #expect(m(overviewJSON(process: "not_running")).worker == .down)
        #expect(m(overviewJSON(process: "not_running", desired: "stopped")).worker == .answering)
        let none = input(nil)
        #expect(NoticeMaterial(none, assess(none)) == NoticeMaterial(approvals: nil, runbooks: nil, worker: nil))
    }
}
