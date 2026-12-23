import Foundation
import NagentClient
import NagentWorkerCore
import Testing

/// The installed nagent, on a home and a state of the test's own (detailed
/// design §10.4). Run by `make contract-test`; without nagent it fails. It
/// never pauses or resumes: that would reach the Mac's own worker.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["NAGENT_CONTRACT_TEST"] == "1"), .serialized)
struct ContractWithNagent {
    // Not under /tmp: nagent refuses a runbook set in a place anyone may write.
    static let home = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/contract-test/home")
    static let id = "20260102T030405Z-0a1b2c3d"
    let client = NagentClient(environment: nagentEnvironment(from: ProcessInfo.processInfo.environment, home: home.path,
                                                             override: ["HOME": home.path]))

    init() throws {
        func write(_ path: String, _ text: String) throws {
            let url = Self.home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try Data(text.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
        try write("project/README", "synthetic\n")
        try write(".config/nagent/config.toml", "[model]\nset = \"local\"\n")
        try write(".config/nagent/models/local.toml", """
            [backend.local]
            kind = "openai"
            base_url = "http://localhost:1/v1"
            [model.main]
            name = "synthetic"
            context_window = 32768

            """)
        try write(".config/nagent/runbooks/set.toml", "[budget]\ndaily_tokens = 1000\ndaily_runs = 1\n")
        try write(".config/nagent/runbooks/synthetic.md", """
            +++
            kind = "task"
            description = "Synthetic"
            project = "\(Self.home.path)/project"
            can = ["read_project"]
            [limits]
            max_awake = "1m"
            [budget]
            tokens_per_run = 100
            [done]
            criteria = "Nothing"
            +++
            Do nothing.

            """)
        let entry = ".local/state/nagent/worker/ledger/\(Self.id)"
        try write("\(entry)/entry.json", """
            {"id":"\(Self.id)","runbook":"synthetic","source":"synthetic","key":"k","title":"Synthetic","ingested":"2026-01-02T03:04:05Z",
             "state":"review","attempts":0,"max_attempts":1,"runbook_hash":"\(String(repeating: "a", count: 64))",
             "history":[{"at":"2026-01-02T03:04:05Z","from":"","to":"review","reason":"discovered"}]}
            """)
        try write("\(entry)/body", "Synthetic task")
        try #require(NagentClient.locate(chosen: nil) != nil, "nagent is not installed")
    }

    func ledgerFiles() throws -> [String: Data] {
        let directory = Self.home.appendingPathComponent(".local/state/nagent/worker/ledger/\(Self.id)")
        return try Dictionary(uniqueKeysWithValues: FileManager.default.contentsOfDirectory(atPath: directory.path).map {
            ($0, try Data(contentsOf: directory.appendingPathComponent($0)))
        })
    }

    @Test func theFourAnswersAreRead() async throws {
        let overview = try await client.overview(chosen: nil).get()
        #expect(overview.ledger?.counts?["review"] == 1, "it looked at the synthetic state")
        let ledger = try await client.ledger(chosen: nil).get()
        #expect(ledger.entries.map(\.id) == [Self.id])
        #expect(ledger.entries.first?.waitingFor == "operator")
        #expect(ledger.runbookError == nil)
        #expect(ledger.changed == overview.ledger?.changed)
        #expect(try await client.failedEntries(chosen: nil).get().entries.isEmpty)
        let detail = try await client.detail(EntryID(Self.id)!, chosen: nil).get().entry
        #expect(detail.body == ForeignText(untrusted: "Synthetic task", from: "task"))
        #expect(detail.runbookNow?.fingerprint?.count == 64)
        #expect(detail.unreadable.isEmpty)
        // A day that is not over, as the app asks for today.
        let days = daySpans(from: Date(), to: Date(), Calendar.current)[0]
        let events = try await client.events(since: Timestamp.argument(days.0), until: Timestamp.argument(days.1), chosen: nil).get()
        #expect(events.days.map(\.date) == [dayName(Date(), Calendar.current)])
    }

    @Test func approvingAnotherRunbookIsRefused() async throws {
        let before = try ledgerFiles()
        let outcome = await client.run(try #require(NagentClient.locate(chosen: nil)),
                                       ["worker", "ledger", "approve", Self.id, "--expect", String(repeating: "0", count: 64)],
                                       CallLimits(seconds: 20, bytes: 1 << 20))
        guard case .exited(3, _, _) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(try ledgerFiles() == before)
    }
}
