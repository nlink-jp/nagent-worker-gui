#if DEBUG
import AppKit
import NagentWorkerCore

/// For checks on a real machine; never in a release. With
/// NAGENT_WORKER_GUI_TRACE set to a directory, each change of the menu bar is
/// written to `trace.log` there with its time and each read of the overview to
/// `reads.log`, and SIGUSR1 opens the panel
/// and writes `panel.png`, after one press of a button that the file `press`
/// there may name. SIGUSR2 acknowledges every past event.
@MainActor
final class DebugAid {
    private let directory: URL
    private var signals: [DispatchSourceSignal] = []

    init?(acknowledge: @escaping @MainActor () -> Void, press: @escaping @MainActor (String) -> Void, open: @escaping @MainActor () -> NSWindow?) {
        guard let path = ProcessInfo.processInfo.environment["NAGENT_WORKER_GUI_TRACE"] else { return nil }
        directory = URL(fileURLWithPath: path)
        Foundation.signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [directory] in
            MainActor.assumeIsolated {
                guard let window = open() else { return }
                let file = directory.appendingPathComponent("press")
                if let name = try? String(contentsOf: file, encoding: .utf8) {
                    try? FileManager.default.removeItem(at: file)
                    press(name.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: directory.appendingPathComponent("panel.png"))
                }
            }
        }
        source.resume()
        Foundation.signal(SIGUSR2, SIG_IGN)
        let second = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
        second.setEventHandler { MainActor.assumeIsolated { acknowledge() } }
        second.resume()
        signals = [source, second]
    }

    func record(_ a: Assessment) {
        let line = "\(Timestamp.argument(Date())) \(a.state.rawValue) [\(badge(a.waitingCount))] problems=\(a.problems.map(\.id)) partial=\(a.partial) stopped=\(String(describing: a.stopped)) failure=\(String(describing: a.failure))\n"
        append(line, to: "trace.log")
    }

    func note(_ what: String) { append("\(Timestamp.argument(Date())) \(what)\n", to: "trace.log") }

    /// With the CPU seconds so far of the app and of the nagents it started.
    func recordRead() {
        func seconds(_ who: Int32) -> Double {
            var use = rusage()
            getrusage(who, &use)
            return Double(use.ru_utime.tv_sec + use.ru_stime.tv_sec) + Double(use.ru_utime.tv_usec + use.ru_stime.tv_usec) / 1e6
        }
        append("\(Timestamp.argument(Date())) \(seconds(RUSAGE_SELF)) \(seconds(RUSAGE_CHILDREN))\n", to: "reads.log")
    }

    private func append(_ line: String, to name: String) {
        let url = directory.appendingPathComponent(name)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: url)
        }
    }
}
#endif
