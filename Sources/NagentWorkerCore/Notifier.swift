import Foundation

/// What to notify of (detailed design §8): only what nagent itself does not.
public enum NoticeKind: String, CaseIterable, Codable, Sendable {
    case approvals, runbooks, workerDown
}

public struct Notice: Equatable, Sendable {
    public let kind: NoticeKind
    /// How many wait now; never a title, a name or an id.
    public let count: Int
}

/// What an assessment says about each kind. nil: it cannot be told now, and
/// nothing is concluded from it.
public struct NoticeMaterial: Equatable, Sendable {
    public enum Worker: Equatable, Sendable { case down, answering, neither }

    public var approvals: Set<String>?
    public var runbooks: Set<String>?
    /// The list of conditions was cut: a name not in it may still wait.
    public var runbooksCut = false
    public var worker: Worker?

    public init(approvals: Set<String>?, runbooks: Set<String>?, worker: Worker?) {
        self.approvals = approvals
        self.runbooks = runbooks
        self.worker = worker
    }

    public init(_ input: AssessmentInput, _ a: Assessment) {
        guard case .current(let o) = input.overview else { return }
        if let list = input.ledger.list, input.ledger.failure == nil, list.runbookError == nil, let changed = o.ledger?.changed, changed == list.changed {
            approvals = Set(list.entries.filter { $0.waitingFor == "operator" }.map { "\($0.id)|\($0.returned == true)" })
        }
        if o.conditions.known {
            runbooks = Set(o.conditions.items.filter { $0.code == "runbook_unconfirmed" }.map { $0.subject?.name ?? "" })
            runbooksCut = o.conditions.truncated == true
        }
        let answers = o.worker.process == "running" || (o.worker.process == "by_hand" && o.worker.responding)
        worker = a.workerDown ? .down : answers || a.stopped != nil ? .answering : .neither
    }
}

public struct Notifier: Equatable, Sendable {
    /// What is kept between launches.
    struct Stored: Codable, Equatable, Sendable {
        var approvals: Set<String> = []
        var runbooks: Set<String> = []
        var workerDown = false
        var sentAt: [String: Date] = [:]
    }

    /// The same kind at most once in this time.
    public static let interval = 600.0
    public static let downFor = 60.0

    private var kept: Stored
    private var downSince: Double?
    private var answeringSince: Double?

    public init(stored: Data?) {
        kept = stored.flatMap { try? JSONDecoder().decode(Stored.self, from: $0) } ?? Stored()
    }

    public var stored: Data { (try? JSONEncoder().encode(kept)) ?? Data() }

    /// `awake`: seconds that do not count sleep.
    public mutating func plan(_ m: NoticeMaterial, enabled: Bool, now: Date, awake: Double) -> [Notice] {
        var out: [Notice] = []
        if let current = m.approvals {
            out += notice(.approvals, current, \.approvals, enabled, now)
        }
        if let current = m.runbooks {
            out += notice(.runbooks, m.runbooksCut ? current.union(kept.runbooks) : current, \.runbooks, enabled, now)
        }
        switch m.worker {
        case nil: answeringSince = nil
        case .down?:
            answeringSince = nil
            if downSince == nil { downSince = awake }
            if !kept.workerDown, let since = downSince, awake - since >= Self.downFor {
                kept.workerDown = true
                if enabled { out.append(Notice(kind: .workerDown, count: 1)) }
            }
        case .neither?: answeringSince = nil
        case .answering?:
            if answeringSince == nil { answeringSince = awake }
            if let since = answeringSince, awake - since >= Self.downFor {
                downSince = nil
                kept.workerDown = false
            }
        }
        return out
    }

    private mutating func notice(_ kind: NoticeKind, _ current: Set<String>, _ path: WritableKeyPath<Stored, Set<String>>,
                                 _ enabled: Bool, _ now: Date) -> [Notice] {
        kept[keyPath: path].formIntersection(current)
        guard !current.subtracting(kept[keyPath: path]).isEmpty else { return [] }
        if enabled {
            // A time in the future is a clock that was set back.
            if let sent = kept.sentAt[kind.rawValue], sent <= now, now.timeIntervalSince(sent) < Self.interval { return [] }
            kept.sentAt[kind.rawValue] = now
        }
        kept[keyPath: path] = current
        return enabled ? [Notice(kind: kind, count: current.count)] : []
    }
}
