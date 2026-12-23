import Darwin
import Foundation
import NagentWorkerCore

/// Starts nagent and takes its answer within limits of time and size
/// (detailed design §2). It never interprets an answer and never repeats a
/// call.
public final class NagentClient: Sendable {
    private let environment: [String: String]
    private let reads = RunningProcesses()
    private let operations = RunningProcesses()

    public init(environment: [String: String]) {
        self.environment = environment
    }

    /// The nagent that would be called now. Looked for before every call: a
    /// Homebrew upgrade changes where the link points.
    public static func locate(chosen: String?) -> String? {
        findNagent(chosen: chosen) { path in
            var info = stat()
            return stat(path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG && access(path, X_OK) == 0
        }
    }

    public func read(_ read: Read, chosen: String?) async -> Result<Data, NagentFailure> {
        guard let path = Self.locate(chosen: chosen) else { return .failure(.notFound) }
        return answer(of: await run(path, read.arguments, read.limits))
    }

    public func overview(chosen: String?) async -> Result<Overview, NagentFailure> {
        let result = await read(.overview, chosen: chosen)
        if case .failure(let failure) = result, case .failed = failure {
            return .failure(overviewFailure(failure, versionAnswer: await read(.version, chosen: chosen)))
        }
        return Self.decode(Overview.self, result)
    }

    public func ledger(chosen: String?) async -> Result<LedgerList, NagentFailure> {
        Self.decode(LedgerList.self, await read(.ledger, chosen: chosen))
    }

    public func failedEntries(chosen: String?) async -> Result<LedgerList, NagentFailure> {
        Self.decode(LedgerList.self, await read(.failedEntries, chosen: chosen))
    }

    public func detail(_ id: EntryID, chosen: String?) async -> Result<EntryDetail, NagentFailure> {
        Self.decode(EntryDetail.self, await read(.detail(id), chosen: chosen))
    }

    public func events(since: String, until: String, chosen: String?) async -> Result<EventList, NagentFailure> {
        Self.decode(EventList.self, await read(.events(since: since, until: until), chosen: chosen))
    }

    /// Sends an operation, once. Quitting does not end it.
    public func send(_ operation: NagentOperation, chosen: String?) async -> ActionAnswer {
        guard let path = Self.locate(chosen: chosen) else { return .notSent }
        return ActionAnswer(operation.action, await run(path, operation.arguments, NagentOperation.limits, operations))
    }

    /// Ends the reads under way, for quitting.
    public func stopReads() {
        reads.killAll()
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ result: Result<Data, NagentFailure>) -> Result<T, NagentFailure> {
        result.flatMap { data in
            do throws(ContractError) {
                return .success(try decodeAnswer(type, from: data))
            } catch {
                return .failure(NagentFailure(error))
            }
        }
    }

    public func run(_ path: String, _ arguments: [String], _ limits: CallLimits) async -> ProcessOutcome {
        await run(path, arguments, limits, reads)
    }

    private func run(_ path: String, _ arguments: [String], _ limits: CallLimits, _ running: RunningProcesses) async -> ProcessOutcome {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [environment] in
                continuation.resume(returning: runLimited(path, arguments, environment, limits, running))
            }
        }
    }
}

/// The reads under way, so that quitting can end them.
final class RunningProcesses: Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var pids = Set<pid_t>()

    func add(_ pid: pid_t) {
        lock.withLock { _ = pids.insert(pid) }
    }

    /// Called before the child is reaped, so that a pid used again by
    /// another process is never signalled.
    func remove(_ pid: pid_t) {
        lock.withLock { _ = pids.remove(pid) }
    }

    func killAll() {
        lock.withLock { pids.forEach { kill($0, SIGKILL) } }
    }
}

private let keptErrorOutput = 64 << 10

/// Runs one process to its end. Blocks its thread; both pipes are read as
/// they fill, so neither can stop the other.
private func runLimited(_ path: String, _ arguments: [String], _ environment: [String: String],
                        _ limits: CallLimits, _ running: RunningProcesses) -> ProcessOutcome {
    var out: [Int32] = [-1, -1], err: [Int32] = [-1, -1]
    guard pipe(&out) == 0 else { return .notStarted("pipe") }
    guard pipe(&err) == 0 else {
        close(out[0]); close(out[1])
        return .notStarted("pipe")
    }
    defer { close(out[0]); close(err[0]) }

    var actions: posix_spawn_file_actions_t?
    posix_spawn_file_actions_init(&actions)
    defer { posix_spawn_file_actions_destroy(&actions) }
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
    posix_spawn_file_actions_adddup2(&actions, out[1], 1)
    posix_spawn_file_actions_adddup2(&actions, err[1], 2)
    posix_spawn_file_actions_addchdir_np(&actions, "/")

    var attributes: posix_spawnattr_t?
    posix_spawnattr_init(&attributes)
    defer { posix_spawnattr_destroy(&attributes) }
    var none = sigset_t(), all = sigset_t()
    sigemptyset(&none)
    sigfillset(&all)
    posix_spawnattr_setsigmask(&attributes, &none)
    posix_spawnattr_setsigdefault(&attributes, &all)
    // Only the three standard descriptors reach the child.
    posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

    var pid: pid_t = 0
    let argv = ([path] + arguments).map { strdup($0) } + [nil]
    let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
    defer { (argv + envp).forEach { free($0) } }
    let spawned = posix_spawn(&pid, path, &actions, &attributes, argv, envp)
    close(out[1])
    close(err[1])
    guard spawned == 0 else { return .notStarted(String(cString: strerror(spawned))) }
    running.add(pid)

    for fd in [out[0], err[0]] { _ = fcntl(fd, F_SETFL, O_NONBLOCK) }
    var output = Data(), errorOutput = Data()
    var open: [Bool] = [true, true]
    var ended: ProcessOutcome?
    var buffer = [UInt8](repeating: 0, count: 64 << 10)
    // Time awake: a call the Mac slept through has not run out of it.
    func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
    let deadline = now() + limits.seconds
    var killAt: Double?
    var exitedAt: Double?

    func stop(_ outcome: ProcessOutcome) {
        guard ended == nil else { return }
        ended = outcome
        kill(pid, SIGTERM)
        killAt = now() + 1
    }

    while true {
        var polled = [pollfd(fd: open[0] ? out[0] : -1, events: Int16(POLLIN), revents: 0),
                      pollfd(fd: open[1] ? err[0] : -1, events: Int16(POLLIN), revents: 0)]
        // A child that ends while something else holds its pipes gives no
        // event, so the wait is short.
        _ = poll(&polled, 2, exitedAt == nil && (open[0] || open[1]) ? 50 : 10)
        for i in 0..<2 where open[i] && polled[i].revents != 0 {
            let n = Darwin.read(i == 0 ? out[0] : err[0], &buffer, buffer.count)
            if n > 0 {
                if i == 0 {
                    if output.count + n > limits.bytes { stop(.tooLarge) }
                    if ended == nil { output.append(contentsOf: buffer[0..<n]) }
                } else if errorOutput.count < keptErrorOutput {
                    errorOutput.append(contentsOf: buffer[0..<min(n, keptErrorOutput - errorOutput.count)])
                }
            } else if n == 0 || (errno != EAGAIN && errno != EINTR) {
                open[i] = false
            }
        }
        if exitedAt == nil {
            var info = siginfo_t()
            if waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0, info.si_pid == pid { exitedAt = now() }
        }
        if let exitedAt, !(open[0] || open[1]) || now() > exitedAt + 1 { break }
        if exitedAt == nil {
            if now() > deadline { stop(.timedOut) }
            if let at = killAt, now() > at {
                kill(pid, SIGKILL)
                killAt = .infinity
            }
        }
    }

    running.remove(pid)
    var status: Int32 = 0
    while waitpid(pid, &status, 0) < 0, errno == EINTR {}
    if let ended { return ended }
    let signal = status & 0x7F
    if signal != 0 { return .signalled(signal) }
    return .exited(code: (status >> 8) & 0xFF, output: output, errorOutput: errorOutput)
}
