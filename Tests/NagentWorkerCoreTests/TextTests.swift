import AppKit
import Foundation
import Testing
@testable import NagentWorkerCore

struct ForeignTextTests {
    func one(_ s: String) -> String { ForeignText(untrusted: s, from: "task").oneLine }

    @Test func breaksAndTabs() {
        #expect(one("a\r\nb\rc\nd\te") == "a⏎b⏎c⏎d⇥e")
        #expect(ForeignText(untrusted: "a\r\n\r\nb\n", from: "task").lines == ["a", "", "b", ""])
    }

    @Test(arguments: [
        ("\u{202E}", "⟨U+202E⟩"), ("\u{2066}", "⟨U+2066⟩"), ("\u{200B}", "⟨U+200B⟩"), ("\u{FEFF}", "⟨U+FEFF⟩"),
        ("\u{1B}", "⟨U+001B⟩"), ("\u{0}", "⟨U+0000⟩"), ("\u{85}", "⟨U+0085⟩"), ("\u{2028}", "⟨U+2028⟩"), ("\u{2029}", "⟨U+2029⟩"),
        ("\u{E000}", "⟨U+E000⟩"), ("\u{378}", "⟨U+0378⟩"), ("\u{3164}", "⟨U+3164⟩"), ("\u{AD}", "⟨U+00AD⟩"),
        ("\u{E0041}", "⟨U+E0041⟩"), ("\u{34F}", "⟨U+034F⟩"),
    ])
    func unseenCharactersAreMadeVisible(_ c: String, _ shown: String) {
        #expect(one("a\(c)b") == "a\(shown)b")
    }

    @Test func whatWritingNeedsStays() {
        for s in ["日本語、テスト。", "e\u{301}", "❤️", "👨‍👩‍👧", "👩🏽‍💻", "🏳️‍🌈", "葛\u{E0100}城", "نص", "a b"] {
            #expect(one(s) == s)
        }
    }

    @Test func theExceptionsReachNoFurther() {
        #expect(one("葛\u{E0100}\u{E0101}") == "葛\u{E0100}⟨U+E0101⟩")
        #expect(one("a\u{E0100}") == "a⟨U+E0100⟩")
        #expect(one("a\u{200D}b") == "a⟨U+200D⟩b")
        #expect(one("👩\u{200D}a") == "👩⟨U+200D⟩a")
        #expect(one("a\u{FE0F}") == "a⟨U+FE0F⟩")
        #expect(one("\u{FE0F}") == "⟨U+FE0F⟩")
    }

    @Test func longLinesAreSplitAndNothingIsCut() {
        let s = String(repeating: "字", count: 4001)
        let lines = ForeignText(untrusted: s + "\nend", from: "task").lines
        #expect(lines.map(\.count) == [2000, 2000, 1, 3])
        #expect(lines.dropLast().joined() == s)
    }
}

struct TimestampTests {
    @Test(arguments: [
        ("2026-12-23T12:00:00Z", 0.0), ("2026-12-23T21:00:00+09:00", 0), ("2026-12-23T03:30:00-08:30", 0),
        ("2026-12-23T12:00:00.25Z", 0.25), ("2026-12-23T12:00:00.250087000+00:00", 0.250087),
    ])
    func reads(_ s: String, _ offset: Double) {
        #expect(abs(Timestamp(s)!.date.timeIntervalSince(t0) - offset) < 1e-5)
    }

    @Test(arguments: ["", "2026-12-23", "2026-12-23T12:00:00", "2026-02-30T00:00:00Z", "2026-13-01T00:00:00Z", "2026-12-23T24:00:00Z",
                      "2026-12-23T12:00:00.Z", "2026-12-23T12:00:00Zx", "2026-12-23 12:00:00Z", "２026-12-23T12:00:00Z"])
    func refuses(_ s: String) { #expect(Timestamp(s) == nil) }

    @Test func agreesWithFoundation() {
        let f = ISO8601DateFormatter()
        for i in stride(from: -1_000_000_000.0, to: 4_000_000_000, by: 12_345_678.9) {
            let date = Date(timeIntervalSince1970: i.rounded(.down))
            #expect(Timestamp(f.string(from: date))?.date == date)
            #expect(Timestamp(Timestamp.argument(date))?.date == date)
        }
    }
}

struct InvocationTests {
    @Test func argumentsAreExact() {
        let id = EntryID("20261223T100000Z-0a1b2c3d")!
        #expect(Read.version.arguments == ["--version"])
        #expect(Read.overview.arguments == ["worker", "status", "--json"])
        #expect(Read.ledger.arguments == ["worker", "ledger", "--json"])
        #expect(Read.failedEntries.arguments == ["worker", "ledger", "--json", "--state", "failed"])
        #expect(Read.detail(id).arguments == ["worker", "ledger", "show", "20261223T100000Z-0a1b2c3d", "--json"])
        #expect(Read.events(since: "a", until: "b").arguments == ["worker", "events", "--since", "a", "--until", "b", "--json"])
    }

    @Test(arguments: ["", "x", "20261223T100000Z-0a1b2c3", "20261223T100000Z-0A1B2C3D", "20261223T100000Z-0a1b2c3d\n", "--state", "20261223T100000Z-0a1b2c3d x"])
    func refusesOtherIDs(_ s: String) { #expect(EntryID(s) == nil) }

    @Test func runbookNames() {
        #expect(RunbookName("label-issue") != nil)
        #expect(RunbookName(String(repeating: "a", count: 64)) != nil)
        for s in ["", "-a", "A", "a b", "a;b", "a\n", String(repeating: "a", count: 65)] { #expect(RunbookName(s) == nil) }
    }

    @Test func versions() {
        func v(_ s: String) -> NagentVersion? { NagentVersion(answer: Data(s.utf8)) }
        #expect(v("nagent version v0.20.0\n") == .required)
        #expect(v("nagent version v0.20.0-3-gabc-dirty") == .required)
        #expect(v("nagent version v0.9.10")! < .required)
        #expect(v("nagent version v1.0.0")! > .required)
        for s in ["", "nagent version dev", "other version v1.0.0", "nagent version v1.0"] { #expect(v(s) == nil) }
    }

    @Test func outcomesAreClassified() {
        #expect(answer(of: .timedOut) == .failure(.timedOut))
        #expect(answer(of: .tooLarge) == .failure(.tooLarge))
        #expect(answer(of: .signalled(9)) == .failure(.launchFailed))
        #expect(answer(of: .notStarted("x")) == .failure(.launchFailed))
        #expect(answer(of: .exited(code: 1, output: Data("x".utf8), errorOutput: Data("why\n".utf8)))
            == .failure(.failed(code: 1, message: ForeignText(untrusted: "why", from: "error"))))
        let failed = NagentFailure.failed(code: 1, message: ForeignText(untrusted: "", from: "error"))
        #expect(overviewFailure(failed, versionAnswer: .failure(.timedOut)) == failed)
        #expect(overviewFailure(failed, versionAnswer: .success(Data("nagent version v0.19.9".utf8))) == .tooOld(found: NagentVersion(0, 19, 9)))
        #expect(overviewFailure(.timedOut, versionAnswer: .success(Data("nagent version v0.19.9".utf8))) == .timedOut)
    }

    @Test func invisibleCharactersThatStayAreCounted() {
        func count(_ s: String) -> Int { ForeignText(untrusted: s, from: "task").invisibleCount }
        #expect(count("葛\u{E0100}城市と辻\u{E0101}") == 2)
        #expect(count("葛\u{E0100}\u{E0101}") == 1, "the second is shown")
        for s in ["日本語", "❤️ 👨‍👩‍👧 🏳️‍🌈 👩🏽‍💻 ©️", "1️⃣", "⭐️☕️", "a\u{202E}b"] { #expect(count(s) == 0, "\(s)") }
        #expect(count("1\u{FE0F}2\u{FE0E}") == 2)
        #expect(count("❤\u{FE0E}") == 1)
        #expect(count("😀\u{FE0F}") == 1, "a picture by itself needs no selector")
    }

    @Test func theCommandToCopy() {
        #expect(confirmCommand(runbook: "label-issue", chosen: nil) == "nagent worker runbooks confirm label-issue")
        #expect(confirmCommand(runbook: "r", chosen: "/My Apps/$(x)/nagent") == "'/My Apps/$(x)/nagent' worker runbooks confirm r")
        for place in ["", "/a'b/nagent", "/a\nb/nagent", "/a\u{202E}b/nagent"] { #expect(confirmCommand(runbook: "r", chosen: place) == nil) }
        for name in [nil, "a b", "a;b", "--x"] { #expect(confirmCommand(runbook: name, chosen: nil) == nil) }
    }

    @Test func aChosenPlaceIsNotReplaced() {
        #expect(findNagent(chosen: "/x/nagent") { $0 != "/x/nagent" } == nil)
        #expect(findNagent(chosen: nil) { _ in true } == "/opt/homebrew/bin/nagent")
        #expect(findNagent(chosen: nil) { $0.hasPrefix("/usr") } == "/usr/local/bin/nagent")
        #expect(findNagent(chosen: nil) { _ in false } == nil)
    }
}

struct SymbolTests {
    @Test func everySymbolGivesAnImage() {
        for name in Symbols.all { #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "\(name)") }
    }

    @Test func badges() {
        #expect([nil, 0, 1, 99, 100].map(badge) == ["?", "", "1", "99", "99+"])
    }
}

struct WordingTests {
    // Copied by hand from nagent v0.20.0's docs/ja/reference/worker-json.ja.md
    // and worker.ja.md, so that a word left out here is found.
    static let conditions = """
        breaker_tripped breaker_unreadable failures_in_a_row runbook_unconfirmed confirmations_unreadable runbook_held
        runbook_never_starts limit_reached count_unreadable tasks_wait_for_next_day runs_without_usage no_runbook_set no_runbooks
        set_not_in_use reload_failed schedule_not_kept schedule_state_restarted schedule_state_not_saved clock_behind
        desired_unreadable binary_missing restart_pending restart_needed configuration_not_loaded telemetry
        notifications_record_restarted notifications_not_sent notifications_held evaluating evaluations_waiting
        evaluations_retrying entries_not_evaluated evaluation_held evaluation_not_started operator_review_off inputs_undone ledger_unreadable
        """.split(whereSeparator: \.isWhitespace).map(String.init)
    static let reasons = """
        discovered time approved rejected intake_approved intake_rejected evaluator_unavailable overruled cancelled retry
        runbook_missing runbook_changed not_reviewed unconfirmed worker_restarted model_set_missing model_set_changed mcp_changed
        reported_failed no_result awake_cap max_turns token_cap unmetered start_failed interrupted daily_tokens
        evaluator_no_answer decided denied unspecified input_unreadable
        """.split(whereSeparator: \.isWhitespace).map(String.init)
    static let missed = """
        asleep stopped not_running clock_changed previous_running no_such_time unconfirmed model_set_held ledger_full ledger_error
        input_undeclared input_missing input_invalid input_too_large
        """.split(whereSeparator: \.isWhitespace).map(String.init)
    static let worker = "start pause resume stop upgrade stopped_at_start signal desired_unreadable binary_missing breaker config"
        .split(separator: " ").map(String.init)

    @Test func everyKnownCodeHasWords() {
        #expect(Wording.knownConditions == Set(Self.conditions))
        #expect(Set(Wording.knownReasons.keys) == Set(Self.reasons))
        #expect(Set(Wording.knownMissedReasons.keys) == Set(Self.missed))
        #expect(Set(Wording.knownWorkerReasons.keys) == Set(Self.worker))
        for language in Language.allCases {
            let w = Wording(language, calendar: tokyo)
            for code in Self.conditions {
                for level in ["problem", "waiting"] {
                    let c = overview(overviewJSON(conditions: [condition(code, level)])).conditions.items[0]
                    #expect(!w.condition(c).what.contains(code), "\(code)")
                }
            }
        }
    }

    /// A problem or a decision without a next step leaves the operator stuck.
    @Test func everyProblemSaysWhatToDo() {
        let info: Set = ["failures_in_a_row", "tasks_wait_for_next_day", "runs_without_usage", "no_runbook_set", "no_runbooks",
                         "schedule_state_restarted", "restart_pending", "telemetry", "notifications_record_restarted",
                         "notifications_not_sent", "notifications_held", "evaluating", "evaluations_waiting", "evaluations_retrying",
                         "entries_not_evaluated", "operator_review_off"]
        for code in Self.conditions where !info.contains(code) {
            let c = overview(overviewJSON(conditions: [condition(code, "problem")])).conditions.items[0]
            #expect(Wording(.en, calendar: tokyo).condition(c).next != nil, "\(code)")
        }
    }

    @Test func englishHasNoJapanese() {
        let en = Wording(.en, calendar: tokyo)
        let all = Self.conditions.map { en.condition(overview(overviewJSON(conditions: [condition($0, "problem")])).conditions.items[0]) }
            .flatMap { [$0.what, $0.next ?? ""] } + Self.reasons.map(en.reason) + Self.missed.map(en.missedReason) + AppState.allCases.map(en.state)
        for s in all { #expect(s.unicodeScalars.allSatisfy { $0.value < 0x3000 }, "\(s)") }
    }

    @Test func unknownWordsAreShownAsTheyAre() {
        let w = Wording(.en, calendar: tokyo)
        #expect(w.reason("a_new_reason") == "a_new_reason")
        #expect(w.reason("exit_-1") == "it ended with an error (exit code -1)")
        #expect(w.missedReason("x") == "x")
        let c = overview(overviewJSON(conditions: [condition("a_new_code", "problem")])).conditions.items[0]
        #expect(w.condition(c) == Advice("A condition nagent reported: a_new_code"))
    }

    @Test func numbersAndTimes() {
        let ja = Wording(.ja, calendar: tokyo), en = Wording(.en, calendar: tokyo)
        #expect([0, 999, 1000, 1_234_567, -1234].map(en.amount) == ["0", "999", "1,000", "1,234,567", "-1,234"])
        #expect([5, 65, 3700, 90000].map(en.duration) == ["5s", "1m 5s", "1h 1m", "1d 1h"])
        #expect(ja.duration(65) == "1 分 5 秒")
        #expect(ja.when(t0, now: t0) == "21:00")
        #expect(ja.when(t0, now: t0.addingTimeInterval(4 * 3600)) == "12/23 21:00")
        #expect(ja.date(t0) == "12 月 23 日（水）")
        #expect(en.date(t0) == "Wed 12/23")
    }

    @Test func languageFollowsTheFirstPreference() {
        #expect(Language(preferred: ["ja-JP", "en"]) == .ja)
        #expect(Language(preferred: ["en-JP", "ja"]) == .en)
        #expect(Language(preferred: ["fr"]) == .en)
        #expect(Language(preferred: []) == .en)
    }

    @Test func theMenuBarIsReadAloud() {
        let w = Wording(.en, calendar: tokyo)
        #expect(w.accessibility(assess(input())) == "nagent worker: Normal, nothing waiting for you")
        #expect(w.accessibility(assess(input(nil))) == "nagent worker: Cannot read the state, number of decisions waiting not known")
    }
}

struct TimelineTests {
    let w = Wording(.en, calendar: tokyo)
    func rows(_ events: [JSON], running: String? = nil) -> [TimelineRow] { timeline(eventList(events).events, runningID: running) }
    func said(_ events: [JSON], running: String? = nil) -> [String] {
        rows(events, running: running).map { [w.timelineTitle($0), w.timelineDetail($0)].compactMap { $0 }.joined(separator: " | ") }
    }

    @Test func aRunIsOneRow() {
        let start = eventJSON("run.start", 0, ["run_id": "r1", "runbook": "a", "kind": "task", "entry_id": "e1"])
        let end = eventJSON("run.end", 65, ["run_id": "r1", "runbook": "a", "kind": "task", "outcome": "failed", "reason": "no_result", "tokens": 1200])
        #expect(said([start, end]) == ["a | failed: it ended without reporting a result, 1m 5s, 1,200 tokens"])
        #expect(rows([start, end])[0].entryID == "e1")
        #expect(rows([start, end])[0].at == t0)
        #expect(said([start]) == ["a | no record of its end"])
        #expect(said([start], running: "r1") == ["a | running"])
        #expect(said([eventJSON("run.end", 0, ["run_id": "r1", "runbook": "a", "kind": "idle", "outcome": "done", "awake_sec": 9])])
            == ["a (idle) | done, from the day before, 9s"])
        #expect(rows([start, start, end, end]).count == 1)
    }

    @Test func otherRows() {
        #expect(said([eventJSON("trigger.missed", 0, ["schedule": "s", "count": 3, "reason": "asleep", "from": iso(0), "to": iso(3600)])])
            == ["s: a schedule was missed (3 times) | the Mac was asleep, 12/23 21:00 – 12/23 22:00"])
        #expect(said([eventJSON("discovery.result", 0, ["runbook": "d", "reported": 3, "accepted": 2])]) == ["d: 3 found, 2 accepted"])
        #expect(said([eventJSON("worker.state", 0, ["from": "running", "to": "paused", "reason": "breaker"])]) == ["Worker: stopped by the breaker | running → paused"])
        #expect(said([eventJSON("worker.state", 0, ["from": "paused", "to": "paused", "reason": "desired_unreadable"])]).first?.contains("→") == false)
        #expect(said([eventJSON("breaker.state", 0, ["runbook": "a", "reason": "denied", "tripped": true])]) == ["a: stopped by the breaker | tool calls were denied"])
        #expect(said([eventJSON("budget.exhausted", 0, ["budget": "runs", "used": 5, "limit": 5])]) == ["Today's limit of runs was reached | 5/5"])
        #expect(said([eventJSON("a.new.event", 0)]) == ["a.new.event"])
        #expect(said([eventJSON("discovery.result", 0, ["runbook": "d", "reported": 0, "accepted": 0]), eventJSON("breaker.state", 0, ["tripped": false]),
                      eventJSON("trigger.fired", 0), eventJSON("trigger.call", 0)]) == [])
    }

    @Test func onlyDecisionsOfTheLedger() {
        for reason in WordingTests.reasons {
            #expect(rows([eventJSON("ledger.state", 0, ["entry_id": "e", "reason": reason])]).count == (decisionReasons.contains(reason) ? 1 : 0), "\(reason)")
        }
        #expect(rows([eventJSON("ledger.state", 0, ["reason": NSNull()])]).isEmpty)
    }

    @Test func newestFirst() {
        #expect(rows([eventJSON("worker.state", 1), eventJSON("worker.state", 3), eventJSON("worker.state", 2)]).map { $0.at.timeIntervalSince(t0) } == [3, 2, 1])
    }

    @Test func whatADayWithoutRowsSays() {
        #expect(dayRecord("recorded", hasEvents: false) == .nothingHappened)
        #expect(dayRecord("recorded", hasEvents: true) == .complete)
        #expect(dayRecord("none", hasEvents: false) == .noRecord)
        #expect(dayRecord(nil, hasEvents: false) == .noRecord)
        #expect(dayRecord("none", hasEvents: true) == .mayHaveGaps)
        #expect(dayRecord("partial", hasEvents: true) == .mayHaveGaps)
        #expect(dayRecord("partial", hasEvents: false) == .mayHaveGaps)
    }
}
