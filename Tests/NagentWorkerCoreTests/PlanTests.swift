import Foundation
import Testing
@testable import NagentWorkerCore

// The plans are values; #expect takes no mutating call, so the tests hold them
// in a box.
final class LedgerPlanBox {
    private var plan = LedgerPlan()
    func overviewRead(_ o: Overview, held: LedgerList?, at now: Double) { plan.overviewRead(o, held: held, at: now) }
    func want(_ reason: LedgerPlan.Reason) { plan.want(reason) }
    func start(at now: Double) -> Bool { plan.start(at: now) }
    func finished(ok: Bool, matches: Bool = true, at now: Double) { plan.finished(ok: ok, matches: matches, at: now) }
    func isRefreshing(at now: Double) -> Bool { plan.isRefreshing(at: now) }
}

final class MissedPlanBox {
    private var plan: MissedPlan
    init(baseline: Date, now: Date, calendar: Calendar) { plan = MissedPlan(baseline: baseline, now: now, calendar: calendar) }
    func overviewRead(eventsChangedAt mark: String?) { plan.overviewRead(eventsChangedAt: mark) }
    func start(at now: Double, wall: Date, calendar: Calendar) -> MissedPlan.Request? { plan.start(at: now, wall: wall, calendar: calendar) }
    func finished(_ result: Result<EventList, NagentFailure>, at now: Double) { plan.finished(result, at: now) }
    func reading(now: Date, calendar: Calendar) -> AssessmentInput.Missed { plan.reading(now: now, calendar: calendar) }
    func prune(now: Date) { plan.prune(now: now) }
}

/// What is read next (detailed design §5.2).
struct LedgerPlanTests {
    func fresh() -> LedgerPlanBox {
        let plan = LedgerPlanBox()
        plan.overviewRead(overview(), held: nil, at: 0)
        #expect(plan.start(at: 0))
        plan.finished(ok: true, at: 0.1)
        plan.overviewRead(overview(), held: ledger(), at: 3)
        return plan
    }

    @Test func readsOnceAtFirstThenOnlyWhenAsked() {
        let plan = fresh()
        #expect(!plan.start(at: 3))
        plan.overviewRead(overview(overviewJSON(changed: "2")), held: ledger(), at: 6)
        #expect(plan.start(at: 6))
        #expect(!plan.start(at: 6.1), "one at a time")
        plan.overviewRead(overview(overviewJSON(changed: "3")), held: ledger(), at: 9)
        #expect(!plan.start(at: 9))
        plan.finished(ok: true, matches: false, at: 9.2)
        #expect(plan.start(at: 9.2), "a reason that came during the read gives one more")
        plan.finished(ok: true, at: 9.4)
        #expect(!plan.start(at: 9.5))
    }

    @Test func aLastingDifferenceIsReadOnceAMinute() {
        let plan = fresh()
        let differs = overview(overviewJSON(counts: ["review": 1]))
        plan.overviewRead(differs, held: ledger(), at: 6)
        #expect(plan.start(at: 6))
        plan.finished(ok: true, at: 6.1)
        plan.overviewRead(differs, held: ledger(), at: 9)
        #expect(!plan.start(at: 9))
        #expect(!plan.start(at: 65.9))
        #expect(plan.start(at: 66))
        plan.finished(ok: true, at: 66.1)
        plan.want(.panelOpened)
        #expect(plan.start(at: 67), "another reason")
        plan.finished(ok: true, at: 67.1)
        plan.want(.actionDone)
        #expect(plan.start(at: 68))
        plan.finished(ok: true, at: 68.1)
        plan.want(.actionDone)
        #expect(plan.start(at: 69), "after each action")
    }

    @Test func aChangeOfTheRunbooksConditionsIsAReason() {
        let plan = fresh()
        let held = overview(overviewJSON(conditions: [condition("runbook_held", "problem", subject: ["kind": "runbook", "name": "r"])]))
        plan.overviewRead(held, held: ledger(), at: 6)
        #expect(plan.start(at: 6))
        plan.finished(ok: true, at: 6.1)
        plan.overviewRead(held, held: ledger(), at: 9)
        #expect(!plan.start(at: 100))
        plan.overviewRead(overview(overviewJSON(conditions: [condition("evaluating", "info")])), held: ledger(), at: 101)
        #expect(plan.start(at: 101))
    }

    @Test func waitsLongerAfterEachFailure() {
        let plan = LedgerPlanBox()
        plan.overviewRead(overview(), held: nil, at: 0)
        #expect(plan.start(at: 0))
        plan.finished(ok: false, at: 0)
        for (now, starts) in [(9.9, false), (10.0, true)] { check(now, starts) }
        plan.finished(ok: false, at: 10)
        for (now, starts) in [(39.9, false), (40.0, true)] { check(now, starts) }
        plan.finished(ok: false, at: 40)
        for (now, starts) in [(99.9, false), (100.0, true)] { check(now, starts) }
        plan.finished(ok: false, at: 100)
        for (now, starts) in [(159.9, false), (160.0, true)] { check(now, starts) }
        plan.finished(ok: true, at: 160)
        #expect(!plan.start(at: 1000))

        func check(_ now: Double, _ starts: Bool) {
            plan.overviewRead(overview(), held: nil, at: now)
            #expect(plan.start(at: now) == starts)
            if starts { plan.overviewRead(overview(), held: ledger(), at: now) }
        }
    }

    @Test func aListOutOfDateStandsForAWhile() {
        let plan = fresh()
        #expect(!plan.isRefreshing(at: 3))
        plan.overviewRead(overview(overviewJSON(changed: "2")), held: ledger(), at: 6)
        #expect(plan.isRefreshing(at: 9.9))
        #expect(!plan.isRefreshing(at: 10))
        _ = plan.start(at: 6)
        plan.finished(ok: true, matches: false, at: 6.3)
        #expect(plan.isRefreshing(at: 9.1), "the list is newer than the overview; the next one catches up")
        plan.overviewRead(overview(overviewJSON(changed: "3")), held: ledger(ledgerJSON(changed: "3")), at: 9)
        #expect(!plan.isRefreshing(at: 9))
        plan.overviewRead(overview(overviewJSON(changed: "4")), held: ledger(ledgerJSON(changed: "3")), at: 12)
        _ = plan.start(at: 12)
        plan.finished(ok: false, at: 12.1)
        #expect(!plan.isRefreshing(at: 12.2), "it could not be read")
    }
}

struct MissedPlanTests {
    /// 2026-12-23 21:00 in Tokyo.
    let wall = t0

    func start(_ plan: MissedPlanBox, _ now: Double = 0, wall: Date? = nil) -> MissedPlan.Request? {
        plan.start(at: now, wall: wall ?? self.wall, calendar: tokyo)
    }

    /// One day read, nothing in it.
    func settled(at offset: Double = -60) -> MissedPlanBox {
        let plan = MissedPlanBox(baseline: wall.addingTimeInterval(-3600), now: wall, calendar: tokyo)
        plan.overviewRead(eventsChangedAt: "a")
        _ = start(plan)
        plan.finished(.success(eventList([eventJSON("worker.state", offset)], days: [("2026-12-23", "recorded")])), at: 0)
        return plan
    }

    @Test func readsDayByDayBackToTheBaseline() {
        let plan = MissedPlanBox(baseline: wall.addingTimeInterval(-2 * day), now: wall, calendar: tokyo)
        #expect(plan.reading(now: wall, calendar: tokyo).daysLeft == 3)
        var asked: [MissedPlan.Request] = []
        while let r = start(plan) {
            #expect(start(plan) == nil, "one at a time")
            asked.append(r)
            plan.finished(.success(eventList()), at: 0)
        }
        #expect(asked == [
            .init(since: "2026-12-22T15:00:00.000Z", until: "2026-12-23T15:00:00.000Z"),
            .init(since: "2026-12-21T15:00:00.000Z", until: "2026-12-22T15:00:00.000Z"),
            .init(since: "2026-12-20T15:00:00.000Z", until: "2026-12-21T15:00:00.000Z"),
        ])
        #expect(plan.reading(now: wall, calendar: tokyo).daysLeft == 0)
    }

    @Test func goesBackAtMost30Days() {
        let plan = MissedPlanBox(baseline: wall.addingTimeInterval(-300 * day), now: wall, calendar: tokyo)
        #expect(plan.reading(now: wall, calendar: tokyo).daysLeft == 31, "30 days touch 31 dates")
    }

    @Test func thenReadsOnlyWhatIsNew() {
        let plan = settled()
        #expect(start(plan) == nil)
        plan.overviewRead(eventsChangedAt: "a")
        #expect(start(plan) == nil)
        plan.overviewRead(eventsChangedAt: nil)
        #expect(start(plan) == nil)
        plan.overviewRead(eventsChangedAt: "b")
        #expect(start(plan) == .init(since: iso(-660), until: "2026-12-23T15:00:00.000Z"), "10 minutes before the last one")
        let missed = eventJSON("trigger.missed", -30, id: "m")
        plan.finished(.success(eventList([missed, missed])), at: 0)
        plan.overviewRead(eventsChangedAt: "c")
        _ = start(plan)
        plan.finished(.success(eventList([missed])), at: 0)
        #expect(plan.reading(now: wall, calendar: tokyo).events.map(\.id) == ["m"], "each once")
    }

    @Test func aClockSetBackHidesNothingNew() {
        let plan = settled(at: 3600)
        plan.overviewRead(eventsChangedAt: "b")
        #expect(start(plan)?.since == iso(-600), "from before now, not from the last event's later time")
    }

    @Test func whatIsNewComesBeforeEarlierDays() {
        let plan = MissedPlanBox(baseline: wall.addingTimeInterval(-2 * day), now: wall, calendar: tokyo)
        plan.overviewRead(eventsChangedAt: "a")
        _ = start(plan)
        plan.overviewRead(eventsChangedAt: "b")
        plan.finished(.success(eventList([eventJSON("worker.state", -60)])), at: 0)
        #expect(start(plan)?.since == iso(-660))
        #expect(plan.reading(now: wall, calendar: tokyo).daysLeft == 2)
        plan.finished(.success(eventList()), at: 0)
        #expect(start(plan)?.since == "2026-12-21T15:00:00.000Z")
    }

    @Test func crossesMidnightInTwoReads() {
        let plan = settled(at: 2 * 3600)
        let next = Timestamp("2026-12-24T00:05:00+09:00")!.date
        plan.overviewRead(eventsChangedAt: "b")
        #expect(start(plan, wall: next) == .init(since: iso(2 * 3600 - 600), until: "2026-12-23T15:00:00.000Z"))
        plan.finished(.success(eventList()), at: 0)
        #expect(start(plan, wall: next) == .init(since: "2026-12-23T15:00:00.000Z", until: "2026-12-24T15:00:00.000Z"))
        plan.finished(.success(eventList()), at: 0)
        #expect(start(plan, wall: next) == nil)
    }

    @Test func readsOnAfterATruncatedAnswer() {
        let plan = MissedPlanBox(baseline: wall.addingTimeInterval(-3600), now: wall, calendar: tokyo)
        _ = start(plan)
        plan.finished(.success(eventList([eventJSON("trigger.missed", -10, id: "late")], truncated: true)), at: 0)
        #expect(plan.reading(now: wall, calendar: tokyo).daysLeft == 1)
        #expect(start(plan) == .init(since: "2026-12-22T15:00:00.000Z", until: iso(-10)))
        plan.finished(.success(eventList([eventJSON("trigger.missed", -20, id: "early")])), at: 0)
        #expect(start(plan) == nil)
        #expect(plan.reading(now: wall, calendar: tokyo).events.map(\.id) == ["early", "late"])
    }

    @Test func stopsAfter20ReadsOfADay() {
        let plan = MissedPlanBox(baseline: wall, now: wall, calendar: tokyo)
        var reads = 0
        while start(plan) != nil {
            reads += 1
            plan.finished(.success(eventList([eventJSON("worker.state", -Double(reads))], truncated: true)), at: 0)
        }
        #expect(reads == 20)
        #expect(plan.reading(now: wall, calendar: tokyo).daysTooLong == 1)
    }

    @Test func anAnswerThatGivesNoWayOnIsNotTakenAsWhole() {
        let plan = MissedPlanBox(baseline: wall, now: wall, calendar: tokyo)
        for _ in 0..<2 {
            #expect(start(plan) != nil)
            plan.finished(.success(eventList([eventJSON("worker.state", -5)], truncated: true)), at: 0)
        }
        #expect(start(plan) == nil)
        #expect(plan.reading(now: wall, calendar: tokyo).daysTooLong == 1)
    }

    @Test func aFailedReadIsTriedAgain() {
        let plan = MissedPlanBox(baseline: wall, now: wall, calendar: tokyo)
        let first = start(plan)
        plan.finished(.failure(.timedOut), at: 0)
        let r = plan.reading(now: wall, calendar: tokyo)
        #expect(r.failure == .timedOut && r.daysLeft == 1)
        #expect(start(plan, 9.9) == nil)
        #expect(start(plan, 10) == first)
        plan.finished(.success(eventList()), at: 10)
        #expect(plan.reading(now: wall, calendar: tokyo) == .init())
    }

    @Test func countsDaysWithoutARecordOfThePeriodOnly() {
        let plan = MissedPlanBox(baseline: wall.addingTimeInterval(-day), now: wall, calendar: tokyo)
        _ = start(plan)
        plan.finished(.success(eventList(days: [("2026-12-23", "partial"), ("2026-12-22", "none"), ("2026-12-21", "none")])), at: 0)
        #expect(plan.reading(now: wall, calendar: tokyo).daysWithoutRecord == 2)
    }

    @Test func daysFollowDaylightSaving() {
        var berlin = Calendar(identifier: .gregorian)
        berlin.timeZone = TimeZone(identifier: "Europe/Berlin")!
        func hours(_ s: String) -> [Double] {
            let d = Timestamp(s)!.date
            return daySpans(from: d, to: d, berlin).map { $0.1.timeIntervalSince($0.0) / 3600 }
        }
        #expect(hours("2026-03-29T12:00:00Z") == [23])
        #expect(hours("2026-10-25T12:00:00Z") == [25])
        #expect(dayName(Timestamp("2026-10-24T22:30:00Z")!.date, berlin) == "2026-10-25")
    }

    @Test func dropsWhatIsTooOld() {
        let plan = settled()
        plan.overviewRead(eventsChangedAt: "b")
        _ = start(plan)
        plan.finished(.success(eventList([eventJSON("trigger.missed", 60, id: "m")])), at: 0)
        #expect(plan.reading(now: wall, calendar: tokyo).events.count == 1)
        plan.prune(now: wall.addingTimeInterval(32 * day))
        #expect(plan.reading(now: wall, calendar: tokyo).events.isEmpty)
    }
}
