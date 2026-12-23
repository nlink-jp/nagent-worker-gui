import Foundation
import NagentClient
import NagentWorkerCore
import Testing
@testable import nagent_worker_gui

/// Leaves no preferences file behind.
private final class MemoryDefaults: UserDefaults {
    private var values: [String: Any] = [:]
    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
}

/// The flow of an action, against a script in place of nagent that logs what
/// would change something. Reads take a moment, so that they can overlap.
@MainActor
struct ActionCenterTests {
    let directory: URL
    let monitor: Monitor
    let center: ActionCenter
    let a = "20261223T100000Z-0000000a", b = "20261223T100000Z-0000000b"

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("nagent-app-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("nagent")
        try Data("""
            #!/bin/sh
            D='\(directory.path)'
            case "$*" in
              *approve*) echo "$*" >> "$D/sent"; sleep 0.4; echo done ;;
              *"ledger show"*) cp "$D/$4" "$D/read.$$"; sleep 0.3; cat "$D/read.$$" ;;
              *) exit 1 ;;
            esac

            """.utf8).write(to: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path.path)
        let defaults = MemoryDefaults()
        defaults.set(path.path, forKey: "nagentPath")
        monitor = Monitor(client: NagentClient(environment: ["PATH": "/usr/bin:/bin"]), defaults: defaults,
                          wording: Wording(.en, calendar: .current))
        center = ActionCenter(monitor: monitor)
        try write(a, runbook: "1")
        try write(b, runbook: "1")
        center.panelOpened()
    }

    func write(_ id: String, runbook: String) throws {
        try Data("""
            {"schema":1,"nagent":"v0.20.0","at":"2026-12-23T12:00:00Z","entry":{"id":"\(id)","state":"review",
            "ingested_at":"2026-12-23T10:00:00Z","waiting_for":"operator","runbook":"r","title":{"text":"Task \(id.suffix(1))","from":"task"},
            "body":{"text":"b","from":"task"},"inputs":{},"history":[],"evaluations":[],"unreadable":[],
            "runbook_now":{"fingerprint":"\(String(repeating: runbook, count: 64))","confirmed":true,"enabled":true,"models":[],
            "text":{"text":"\(runbook)","from":"runbook"}}}}
            """.utf8).write(to: directory.appendingPathComponent(id), options: .atomic)
    }

    var sent: [String] {
        ((try? String(contentsOf: directory.appendingPathComponent("sent"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    func until(_ done: () -> Bool) async throws {
        for _ in 0..<1000 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(done())
    }

    var shown: String? {
        if case .read(let e) = center.detail { e.runbookNow?.text?.oneLine } else { nil }
    }

    func open(_ id: String) async throws {
        center.open(id)
        try await until { shown != nil }
    }

    @Test func whatWasSeenIsSentOnce() async throws {
        try await open(a)
        center.choose(.approve)
        #expect(sent.isEmpty && center.confirming == .approve)
        center.confirm()
        center.confirm()
        try await until { center.answer != nil }
        #expect(center.answer?.answer == .accepted(ForeignText(untrusted: "done", from: "nagent")))
        #expect(sent == ["worker ledger approve \(a) --expect \(String(repeating: "1", count: 64))"])
    }

    /// A read that ends while the question is shown replaces what is on the
    /// screen, not what was asked about.
    @Test func aRunbookSwappedUnderTheQuestionIsNotApproved() async throws {
        try await open(a)
        try write(a, runbook: "2")
        center.choose(.approve)
        center.confirm()
        try await until { center.answer != nil }
        #expect(center.answer?.answer == .changedSinceSeen)
        #expect(shown == "1", "the new one is still being read")
        center.choose(.approve)
        #expect(center.confirming == nil, "nothing is asked about what is going to change")
        try await until { shown == "2" && !center.settling }
        #expect(sent.isEmpty)
    }

    /// The buttons change once the answer is here, and the second click of a
    /// double click must not press the one that took the first one's place.
    @Test func aSecondClickPressesNothing() async throws {
        try await open(a)
        center.choose(.approve)
        center.confirm()
        try await until { center.answer != nil }
        let answered = ContinuousClock.now
        while center.settling {
            center.choose(.cancel)
            #expect(center.sending == nil)
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(ContinuousClock.now - answered > .seconds(1))
        #expect(center.answer != nil, "it stays until something else is done")
        center.choose(.approve)
        #expect(center.confirming == .approve)
    }

    @Test func aReadOfAPageLeftBehindIsDropped() async throws {
        try write(b, runbook: "2")
        center.open(a)
        try await Task.sleep(for: .milliseconds(100))
        center.open(b)
        try await until { shown != nil }
        #expect(shown == "2")
        try await Task.sleep(for: .milliseconds(300))
        #expect(shown == "2")
    }

    @Test func anAnswerNamesItsTaskOnAnotherPage() async throws {
        try await open(a)
        center.choose(.approve)
        center.confirm()
        try await open(b)
        try await until { center.answer != nil }
        #expect(center.page == .entry(EntryID(b)!))
        #expect(center.answer?.about == .init(id: EntryID(a)!, name: "r: Task a"))
    }

    @Test func leavingThePageDropsTheQuestion() async throws {
        try await open(a)
        center.choose(.approve)
        center.open(b)
        center.confirm()
        #expect(center.sending == nil)
        #expect(center.back() && !center.back())
    }

    @Test func aFailureThatCameWhileClosedIsKept() async throws {
        try await open(a)
        try write(a, runbook: "2")
        center.choose(.approve)
        center.confirm()
        center.panelClosed()
        try await until { center.answer != nil }
        center.panelOpened()
        #expect(center.answer?.answer == .changedSinceSeen && center.answer?.about?.id.text == a)
        center.panelClosed()
        #expect(center.answer == nil)
    }
}
