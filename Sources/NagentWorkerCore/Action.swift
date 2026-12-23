import Foundation

/// What the operator can do (detailed design §6). Whether it may be done is
/// nagent's to decide; here is only what is offered, what is compared, what
/// is sent and how the answer reads.
public enum Action: String, CaseIterable, Sendable {
    case approve, overrule, reject, cancel, retry, pause, resume

    /// Those that let something run ask once more.
    public var needsConfirmation: Bool { self == .approve || self == .overrule || self == .resume }
    public var isApproval: Bool { self == .approve || self == .overrule }
}

/// A runbook's fingerprint in its fixed form.
public struct Fingerprint: Equatable, Sendable {
    public let text: String

    public init?(_ text: String) {
        guard text.wholeMatch(of: /[0-9a-f]{64}/) != nil else { return nil }
        self.text = text
    }
}

// MARK: - What is offered (§6.1)

public func actions(for e: LedgerEntry) -> [Action] {
    var out: [Action] = []
    if e.state == "review", e.waitingFor == "operator" { out.append(.approve) }
    if e.overrulable == true { out.append(.overrule) }
    if e.state == "review" { out.append(.reject) }
    if ["review", "queued", "running"].contains(e.state), e.cancelRequested != true { out.append(.cancel) }
    if e.failureID != nil { out.append(.retry) }
    return out
}

/// Both, when a breaker has tripped in a worker that should run.
public func workerActions(_ o: Overview) -> [Action] {
    guard o.worker.process != "not_registered" else { return [] }
    var out: [Action] = []
    if o.worker.desired == nil || o.worker.desired == "paused" || o.worker.desired == "stopped" || isBreakerTripped(o) { out.append(.resume) }
    if o.worker.desired == "running", o.worker.process != "stopped" { out.append(.pause) }
    return out
}

private func breakers(_ o: Overview) -> [Condition] {
    o.conditions.items.filter { $0.code == "breaker_tripped" || $0.code == "breaker_unreadable" }
}

public func isBreakerTripped(_ o: Overview) -> Bool { !breakers(o).isEmpty }

public func trippedBreakers(_ o: Overview) -> [Condition] { breakers(o) }

// MARK: - What must have been seen (§6.4)

/// Why an entry cannot be approved here.
public enum ApprovalBlock: Equatable, Hashable, Sendable {
    case runbookSet(ForeignText)
    case runbookGone
    case unconfirmed
    case disabled
    /// Fields that could not be read: they would be approved unseen.
    case unseen([String])
    case unexpectedForm
}

public func approvalBlocks(_ e: EntryDetail.Entry) -> [ApprovalBlock] {
    var out: [ApprovalBlock] = []
    if let error = e.runbookError { out.append(.runbookSet(error)) }
    if e.runbookNow == nil, e.runbookError == nil { out.append(.runbookGone) }
    var unseen = e.unreadable
    func need(_ name: String, _ known: Bool) { if !known, !unseen.contains(name) { unseen.append(name) } }
    need("body", e.body != nil)
    need("inputs", e.inputs != nil)
    need("evaluations", e.evaluations != nil)
    if let r = e.runbookNow {
        if r.confirmed != true { out.append(.unconfirmed) }
        if r.enabled != true { out.append(.disabled) }
        need("models", r.models != nil)
        need("runbook text", r.text != nil)
        need("fingerprint", r.fingerprint != nil)
        if let f = r.fingerprint, Fingerprint(f) == nil { out.append(.unexpectedForm) }
    }
    if EntryID(e.summary.id) == nil, !out.contains(.unexpectedForm) { out.append(.unexpectedForm) }
    if !unseen.isEmpty { out.append(.unseen(unseen)) }
    return out
}

/// Characters that cannot be seen in what an approval rests on.
public func invisibleCount(_ e: EntryDetail.Entry) -> Int {
    ([e.summary.title, e.summary.foundBy, e.key, e.body, e.runbookNow?.text].compactMap { $0 } + (e.inputs ?? [:]).values).reduce(0) { $0 + $1.invisibleCount }
}

// MARK: - What is compared before sending (§6.2)

public struct SeenEntry: Equatable, Sendable {
    let state: String
    let history: [EntryDetail.Move]
    let evaluations: [EntryDetail.Evaluation]?
    let failureID: String?
    let fingerprint: String?
    let confirmed: Bool?
    let enabled: Bool?
    let models: [EntryDetail.Model]?

    public init(_ e: EntryDetail.Entry) {
        state = e.summary.state
        history = e.history
        evaluations = e.evaluations
        failureID = e.summary.failureID
        fingerprint = e.runbookNow?.fingerprint
        confirmed = e.runbookNow?.confirmed
        enabled = e.runbookNow?.enabled
        models = e.runbookNow?.models
    }
}

/// For resume: it clears the breaker too, so that must be the one seen.
public struct SeenWorker: Equatable, Sendable {
    struct Breaker: Equatable, Sendable {
        let code: String
        let runbook: String?
        let failures: [Condition.Failure]?
    }

    let desired: String?
    let breakers: [Breaker]

    public init(_ o: Overview) {
        desired = o.worker.desired
        breakers = NagentWorkerCore.trippedBreakers(o).map { Breaker(code: $0.code, runbook: $0.subject?.name, failures: $0.values?.failures) }
    }
}

// MARK: - What is sent, and its answer (§6.3)

/// The only way to a call that changes something.
public struct NagentOperation: Equatable, Sendable {
    public let action: Action
    public let arguments: [String]

    public static let limits = CallLimits(seconds: 60, bytes: 1 << 20)

    /// nil when the entry does not offer the action, or an approval is blocked.
    public init?(_ action: Action, on e: EntryDetail.Entry) {
        guard NagentWorkerCore.actions(for: e.summary).contains(action), let id = EntryID(e.summary.id) else { return nil }
        let ledger = ["worker", "ledger"]
        switch action {
        case .approve, .overrule:
            guard approvalBlocks(e).isEmpty, let print = e.runbookNow?.fingerprint.flatMap(Fingerprint.init) else { return nil }
            arguments = ledger + ["approve", id.text] + (action == .overrule ? ["--overrule"] : []) + ["--expect", print.text]
        case .reject, .cancel, .retry:
            arguments = ledger + [action.rawValue, id.text]
        case .pause, .resume:
            return nil
        }
        self.action = action
    }

    public init?(_ action: Action, on o: Overview) {
        guard action == .pause || action == .resume, workerActions(o).contains(action) else { return nil }
        self.action = action
        arguments = ["worker", action.rawValue]
    }
}

public enum ActionAnswer: Equatable, Sendable {
    case accepted(ForeignText?)
    /// nagent found another runbook than the one shown.
    case runbookChanged
    case refused(ForeignText)
    /// Pause and resume can have worked in part.
    case maybePartly(ForeignText)
    /// It may have gone through. It is never sent again by itself.
    case unknown
    case notSent
    /// The read before sending found something else than was shown.
    case changedSinceSeen
    /// The read before sending gave no answer, so nothing was sent.
    case notReread(NagentFailure)

    public init(_ action: Action, _ outcome: ProcessOutcome) {
        func text(_ data: Data, _ from: String) -> ForeignText {
            ForeignText(untrusted: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), from: from)
        }
        switch outcome {
        case .exited(0, let output, _):
            let said = text(output, "nagent")
            self = .accepted(said.oneLine.isEmpty ? nil : said)
        case .exited(3, _, _) where action.isApproval: self = .runbookChanged
        case .exited(_, _, let error):
            self = action == .pause || action == .resume ? .maybePartly(text(error, "error")) : .refused(text(error, "error"))
        case .signalled, .timedOut, .tooLarge: self = .unknown
        case .notStarted: self = .notSent
        }
    }

    /// Kept for the next opening when it came while the panel was closed.
    public var needsAttention: Bool { if case .accepted = self { false } else { true } }
}
