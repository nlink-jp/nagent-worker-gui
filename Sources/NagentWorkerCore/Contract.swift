import Foundation

// The answers of nagent v0.20.0 (`schema` 1; detailed design §3). A field
// that is missing and one that is null both read as nil, "not known"; a
// field of another type makes the whole answer unreadable. Nothing is
// filled in with 0 or an empty value.

public let supportedSchema = 1

/// Why an answer could not be turned into its type.
public enum ContractError: Error, Equatable, Sendable {
    case tooNew(schema: Int)
    case unreadable(String)
}

private struct Head: Decodable {
    let schema: Int
}

public func decodeAnswer<T: Decodable>(_ type: T.Type, from data: Data) throws(ContractError) -> T {
    let decoder = JSONDecoder()
    do {
        let schema = try decoder.decode(Head.self, from: data).schema
        if schema > supportedSchema { throw ContractError.tooNew(schema: schema) }
        if schema < supportedSchema { throw ContractError.unreadable("schema \(schema)") }
        return try decoder.decode(type, from: data)
    } catch let error as ContractError {
        throw error
    } catch let error as DecodingError {
        throw .unreadable(describe(error))
    } catch {
        throw .unreadable("not JSON")
    }
}

/// Names the field at fault, never its content.
private func describe(_ error: DecodingError) -> String {
    func path(_ c: DecodingError.Context) -> String {
        let p = c.codingPath.map { $0.intValue.map { "[\($0)]" } ?? $0.stringValue }.joined(separator: ".")
        return p.isEmpty ? "the answer" : p
    }
    switch error {
    case .keyNotFound(let key, let c): return "\(path(c)): \(key.stringValue) is missing"
    case .valueNotFound(_, let c): return "\(path(c)) is null"
    case .typeMismatch(_, let c): return "\(path(c)) has another type"
    case .dataCorrupted(let c): return c.codingPath.isEmpty ? "not JSON" : "\(path(c)) has another form"
    @unknown default: return "not JSON"
    }
}

/// Numbers by name. One that is null, or not there, is not known.
public struct Counts: Decodable, Equatable, Sendable {
    private let numbers: [String: Int?]

    public init(from decoder: any Decoder) throws {
        numbers = try decoder.singleValueContainer().decode([String: Int?].self)
    }

    public subscript(name: String) -> Int? { numbers[name] ?? nil }

    /// Whether there is any, as far as can be told: a number that is there
    /// but not known counts as some.
    public func hasSome(_ name: String) -> Bool { numbers[name].map { $0 != 0 } ?? false }
}

// MARK: - Overview

public struct Overview: Decodable, Equatable, Sendable {
    public let nagent: String
    public let at: Timestamp
    public let worker: Worker
    public let next: [Next]?
    public let held: [Held]?
    public let conditions: Conditions
    public let today: Today?
    public let running: Running?
    public let ledger: LedgerCounts?

    public struct Worker: Decodable, Equatable, Sendable {
        public let process: String
        public let responding: Bool
        public let desired: String?
        public let version: String?
        public let heartbeatAt: Timestamp?
        public let runbooks: Int?
        public let eventsChangedAt: Timestamp?

        enum CodingKeys: String, CodingKey {
            case process, responding, desired, version, runbooks
            case heartbeatAt = "heartbeat_at", eventsChangedAt = "events_changed_at"
        }
    }

    public struct Next: Decodable, Equatable, Sendable {
        public let schedule: String?
        public let at: Timestamp?
    }

    public struct Held: Decodable, Equatable, Sendable {
        public let runbook: String?
        public let reason: String?
        public let starts: Int?
        public let calls: Int?
    }

    public struct Conditions: Decodable, Equatable, Sendable {
        public let known: Bool
        public let truncated: Bool?
        public let items: [Condition]
    }

    public struct Today: Decodable, Equatable, Sendable {
        public let tokens: Count?
        public let runs: Count?
        public let evaluations: Count?
    }

    public struct Count: Decodable, Equatable, Sendable {
        public let used: Int?
        public let max: Int?
    }

    public struct Running: Decodable, Equatable, Sendable {
        public let runID: String?
        public let runbook: String?
        public let kind: String?
        public let entryID: String?
        public let startedAt: Timestamp?
        public let tokens: Int?
        public let cap: Int?
        public let modelCalls: Int?
        public let toolCalls: ToolCalls?

        enum CodingKeys: String, CodingKey {
            case runbook, kind, tokens, cap
            case runID = "run_id", entryID = "entry_id", startedAt = "started_at"
            case modelCalls = "model_calls", toolCalls = "tool_calls"
        }
    }

    public struct ToolCalls: Decodable, Equatable, Sendable {
        public let total: Int?
        public let items: [ToolCall]?
    }

    public struct ToolCall: Decodable, Equatable, Sendable {
        public let tool: String?
        public let startedAt: Timestamp?
        public let ms: Int?
        public let outcome: String?

        enum CodingKeys: String, CodingKey {
            case tool, ms, outcome
            case startedAt = "started_at"
        }
    }

    public struct LedgerCounts: Decodable, Equatable, Sendable {
        public let counts: Counts?
        public let waitingFor: Counts?
        public let unreadable: Int?
        public let changed: String?
        public let counted: String?

        enum CodingKeys: String, CodingKey {
            case counts, unreadable, changed, counted
            case waitingFor = "waiting_for"
        }
    }
}

/// Something that holds now. `level` decides what the app makes of it.
public struct Condition: Decodable, Equatable, Sendable {
    public let code: String
    public let level: String
    public let subject: Subject?
    public let values: Values?
    public let detail: ForeignText?
    public let since: Timestamp?

    public struct Subject: Decodable, Equatable, Sendable {
        public let kind: String?
        public let name: String?
    }

    public struct Values: Decodable, Equatable, Sendable {
        public var count, limit, used, max, tokensLeft, tokensPerRun, dailyTokens, queued, seconds: Int?
        public var first, runbook, blocks, why, `for`: String?
        public var changed: [String]?
        public var failures: [Failure]?

        enum CodingKeys: String, CodingKey {
            case count, limit, used, max, queued, seconds, first, runbook, blocks, why, `for`, changed, failures
            case tokensLeft = "tokens_left", tokensPerRun = "tokens_per_run", dailyTokens = "daily_tokens"
        }
    }

    public struct Failure: Decodable, Equatable, Sendable {
        public let at: Timestamp?
        public let runID: String?
        public let reason: String?
        public let denials: Int?

        enum CodingKeys: String, CodingKey {
            case at, reason, denials
            case runID = "run_id"
        }
    }
}

// MARK: - Ledger

public struct LedgerList: Decodable, Equatable, Sendable {
    public let nagent: String
    public let at: Timestamp
    public let changed: String?
    public let counts: Counts?
    public let unreadable: Int?
    public let omitted: Counts
    /// Each id once: of entries that repeat one, the first (§3.2).
    public let entries: [LedgerEntry]
    public let runbookError: ForeignText?

    enum CodingKeys: String, CodingKey {
        case nagent, at, changed, counts, unreadable, omitted, entries
        case runbookError = "runbook_error"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nagent = try c.decode(String.self, forKey: .nagent)
        at = try c.decode(Timestamp.self, forKey: .at)
        changed = try c.decodeIfPresent(String.self, forKey: .changed)
        counts = try c.decodeIfPresent(Counts.self, forKey: .counts)
        unreadable = try c.decodeIfPresent(Int.self, forKey: .unreadable)
        omitted = try c.decode(Counts.self, forKey: .omitted)
        var seen = Set<String>()
        entries = try c.decode([LedgerEntry].self, forKey: .entries).filter { seen.insert($0.id).inserted }
        runbookError = try c.decodeIfPresent(ForeignText.self, forKey: .runbookError)
    }
}

public struct LedgerEntry: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let state: String
    public let ingestedAt: Timestamp
    public let runbook: String?
    public let title: ForeignText?
    public let foundBy: ForeignText?
    public let trigger: String?
    public let tag: String?
    public let lastReason: String?
    public let attempts: Int?
    public let maxAttempts: Int?
    public let finishedAt: Timestamp?
    public let failureID: String?
    public let overrulable: Bool?
    public let cancelRequested: Bool?
    public let returned: Bool?
    public let waitingFor: String?
    public let why: String?

    enum CodingKeys: String, CodingKey {
        case id, state, runbook, title, trigger, tag, attempts, overrulable, returned, why
        case ingestedAt = "ingested_at", foundBy = "found_by", lastReason = "last_reason"
        case maxAttempts = "max_attempts", finishedAt = "finished_at", failureID = "failure_id"
        case cancelRequested = "cancel_requested", waitingFor = "waiting_for"
    }
}

// MARK: - Detail

public struct EntryDetail: Decodable, Equatable, Sendable {
    public let nagent: String
    public let at: Timestamp
    public let entry: Entry

    public struct Entry: Decodable, Equatable, Sendable {
        /// The fields a list gives, too.
        public let summary: LedgerEntry
        public let key: ForeignText?
        public let body: ForeignText?
        public let inputs: [String: ForeignText]?
        public let history: [Move]
        public let evaluations: [Evaluation]?
        public let runs: [Run]?
        public let lastResult: Result?
        public let runbookNow: RunbookNow?
        public let runbookError: ForeignText?
        public let unreadable: [String]

        enum CodingKeys: String, CodingKey {
            case key, body, inputs, history, evaluations, runs, unreadable
            case lastResult = "last_result", runbookNow = "runbook_now", runbookError = "runbook_error"
        }

        public init(from decoder: any Decoder) throws {
            summary = try LedgerEntry(from: decoder)
            let c = try decoder.container(keyedBy: CodingKeys.self)
            key = try c.decodeIfPresent(ForeignText.self, forKey: .key)
            body = try c.decodeIfPresent(ForeignText.self, forKey: .body)
            inputs = try c.decodeIfPresent([String: ForeignText].self, forKey: .inputs)
            history = try c.decode([Move].self, forKey: .history)
            evaluations = try c.decodeIfPresent([Evaluation].self, forKey: .evaluations)
            runs = try c.decodeIfPresent([Run].self, forKey: .runs)
            lastResult = try c.decodeIfPresent(Result.self, forKey: .lastResult)
            runbookNow = try c.decodeIfPresent(RunbookNow.self, forKey: .runbookNow)
            runbookError = try c.decodeIfPresent(ForeignText.self, forKey: .runbookError)
            unreadable = try c.decode([String].self, forKey: .unreadable)
        }
    }

    public struct Move: Decodable, Equatable, Sendable {
        public let at: Timestamp?
        public let from: String?
        public let to: String?
        public let reason: String?
    }

    public struct Evaluation: Decodable, Equatable, Sendable {
        public let at: Timestamp?
        public let by: String?
        public let verdict: String?
        public let code: String?
        public let reason: ForeignText?
        public let problem: ForeignText?
        public let modelSet: String?
        public let model: String?
        public let attempt: Int?

        enum CodingKeys: String, CodingKey {
            case at, by, verdict, code, reason, problem, model
            case modelSet = "model_set", attempt = "try"
        }
    }

    public struct Run: Decodable, Equatable, Sendable {
        public let runID: String?
        public let tokens: Int?
        public let modelCalls: Int?

        enum CodingKeys: String, CodingKey {
            case tokens
            case runID = "run_id", modelCalls = "model_calls"
        }
    }

    public struct Result: Decodable, Equatable, Sendable {
        public let status: String?
        public let summary: ForeignText?
    }

    public struct RunbookNow: Decodable, Equatable, Sendable {
        public let fingerprint: String?
        public let confirmed: Bool?
        public let enabled: Bool?
        public let modelSet: String?
        public let models: [Model]?
        public let text: ForeignText?

        enum CodingKeys: String, CodingKey {
            case fingerprint, confirmed, enabled, models, text
            case modelSet = "model_set"
        }
    }

    /// Where one use of a model sends its data.
    public struct Model: Decodable, Equatable, Sendable {
        public let use: String?
        public let kind: String?
        public let model: String?
        public let project: String?
        public let location: String?
        public let bucket: String?
        public let origin: String?
    }
}

// MARK: - Events

public struct EventList: Decodable, Equatable, Sendable {
    public let nagent: String
    public let at: Timestamp
    public let truncated: Bool
    public let events: [Event]
    public let days: [Day]

    public struct Day: Decodable, Equatable, Sendable {
        public let date: String
        public let record: String
        public let returned: Bool
    }
}

public struct Event: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let at: Timestamp
    public let event: String

    public let kind, runbook, runID, entryID, schedule, outcome, reason, budget: String?
    /// A state, or for `trigger.missed` a time.
    public let from, to: String?
    public let count, tokens, attempt, awakeSec, denials, reported, accepted, used, limit: Int?
    public let tripped: Bool?

    enum CodingKeys: String, CodingKey {
        case id, at, event, kind, runbook, schedule, outcome, reason, budget, from, to
        case count, tokens, attempt, denials, reported, accepted, used, limit, tripped
        case runID = "run_id", entryID = "entry_id", awakeSec = "awake_sec"
    }
}
