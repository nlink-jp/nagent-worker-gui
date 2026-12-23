import Foundation

/// An entry's id in its fixed form; nothing else becomes an argument.
public struct EntryID: Equatable, Hashable, Sendable {
    public let text: String

    public init?(_ text: String) {
        guard text.wholeMatch(of: /[0-9]{8}T[0-9]{6}Z-[0-9a-f]{8}/) != nil else { return nil }
        self.text = text
    }
}

/// A runbook's name in its fixed form.
public struct RunbookName: Equatable, Hashable, Sendable {
    public let text: String

    public init?(_ text: String) {
        guard text.wholeMatch(of: /[a-z0-9][a-z0-9\-]{0,63}/) != nil else { return nil }
        self.text = text
    }
}

/// A call that reads (detailed design §2.2).
public enum Read: Equatable, Sendable {
    case version
    case overview
    case ledger
    case failedEntries
    case detail(EntryID)
    /// Times go to nagent as text: the end of a further read is an event's
    /// time exactly as nagent gave it.
    case events(since: String, until: String)

    public var arguments: [String] {
        switch self {
        case .version: return ["--version"]
        case .overview: return ["worker", "status", "--json"]
        case .ledger: return ["worker", "ledger", "--json"]
        case .failedEntries: return ["worker", "ledger", "--json", "--state", "failed"]
        case .detail(let id): return ["worker", "ledger", "show", id.text, "--json"]
        case .events(let since, let until): return ["worker", "events", "--since", since, "--until", until, "--json"]
        }
    }

    public var limits: CallLimits {
        switch self {
        case .version: return CallLimits(seconds: 2, bytes: 4 << 10)
        case .overview: return CallLimits(seconds: 2, bytes: 4 << 20)
        case .ledger, .failedEntries: return CallLimits(seconds: 10, bytes: 32 << 20)
        case .detail: return CallLimits(seconds: 10, bytes: 8 << 20)
        case .events: return CallLimits(seconds: 20, bytes: 32 << 20)
        }
    }
}

public struct CallLimits: Equatable, Sendable {
    public let seconds: Double
    public let bytes: Int

    public init(seconds: Double, bytes: Int) {
        self.seconds = seconds
        self.bytes = bytes
    }
}

/// How a process ended.
public enum ProcessOutcome: Equatable, Sendable {
    case exited(code: Int32, output: Data, errorOutput: Data)
    case signalled(Int32)
    case timedOut
    case tooLarge
    case notStarted(String)
}

/// Why nagent gave no answer (detailed design §2.3).
public enum NagentFailure: Error, Equatable, Sendable {
    case notFound
    case tooOld(found: NagentVersion)
    case tooNew
    case timedOut
    case tooLarge
    case unreadable(String)
    case failed(code: Int32, message: ForeignText)
    case launchFailed

    public init(_ error: ContractError) {
        switch error {
        case .tooNew: self = .tooNew
        case .unreadable(let what): self = .unreadable(what)
        }
    }
}

/// The bytes of a successful answer, or the kind of failure.
public func answer(of outcome: ProcessOutcome) -> Result<Data, NagentFailure> {
    switch outcome {
    case .exited(0, let output, _): return .success(output)
    case .exited(let code, _, let errorOutput):
        let text = String(decoding: errorOutput, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return .failure(.failed(code: code, message: ForeignText(untrusted: text, from: "error")))
    case .signalled, .notStarted: return .failure(.launchFailed)
    case .timedOut: return .failure(.timedOut)
    case .tooLarge: return .failure(.tooLarge)
    }
}

/// An overview that failed because nagent is older than the JSON answers is
/// told by nagent's version, never by the wording of its error.
public func overviewFailure(_ failure: NagentFailure, versionAnswer: Result<Data, NagentFailure>) -> NagentFailure {
    guard case .failed = failure, case .success(let data) = versionAnswer,
          let version = NagentVersion(answer: data), version < .required else { return failure }
    return .tooOld(found: version)
}

public struct NagentVersion: Comparable, Sendable, CustomStringConvertible {
    public let major, minor, patch: Int

    public static let required = NagentVersion(0, 20, 0)

    public init(_ major: Int, _ minor: Int, _ patch: Int) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    /// Reads "nagent version v0.20.0", with or without a build's suffix.
    public init?(answer: Data) {
        let text = String(decoding: answer, as: UTF8.self)
        guard let m = text.prefixMatch(of: /nagent version v([0-9]{1,6})\.([0-9]{1,6})\.([0-9]{1,6})(?:[\-+\s]|$)/),
              let major = Int(m.1), let minor = Int(m.2), let patch = Int(m.3) else { return nil }
        self.init(major, minor, patch)
    }

    public static func < (a: NagentVersion, b: NagentVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }

    public var description: String { "v\(major).\(minor).\(patch)" }
}

public let defaultNagentPlaces = ["/opt/homebrew/bin/nagent", "/usr/local/bin/nagent"]

/// The nagent to call. A chosen place is the only one looked at, even when
/// there is nothing there.
public func findNagent(chosen: String?, isExecutable: (String) -> Bool) -> String? {
    if let chosen { return isExecutable(chosen) ? chosen : nil }
    return defaultNagentPlaces.first(where: isExecutable)
}

/// The environment nagent gets: made anew, so that no NAGENT_ variable of
/// the login session reaches it.
public func nagentEnvironment(from own: [String: String], home: String, override: [String: String] = [:]) -> [String: String] {
    var env = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": own["HOME"] ?? home]
    for name in ["USER", "LOGNAME", "TMPDIR"] {
        env[name] = own[name]
    }
    return env.merging(override) { $1 }
}

/// The one command the app offers to copy (detailed design §6.5). nil when a
/// part of it could mean something else to a shell.
public func confirmCommand(runbook: String?, chosen: String?) -> String? {
    guard let name = runbook.flatMap(RunbookName.init) else { return nil }
    var program = "nagent"
    if let chosen {
        guard !chosen.isEmpty, chosen.unicodeScalars.allSatisfy({ s in
            s != "'" && s.properties.generalCategory != .control && !s.properties.isDefaultIgnorableCodePoint
        }) else { return nil }
        program = "'\(chosen)'"
    }
    return "\(program) worker runbooks confirm \(name.text)"
}
