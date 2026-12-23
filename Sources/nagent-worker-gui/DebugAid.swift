#if DEBUG
import AppKit
import NagentWorkerCore

/// For checks on a real machine; never in a release. With
/// NAGENT_WORKER_GUI_TRACE set to a directory, each change of the menu bar is
/// written to `trace.log` there with its time, and SIGUSR1 opens the panel
/// and writes `panel.png`. SIGUSR2 acknowledges every past event.
@MainActor
final class DebugAid {
    private let directory: URL
    private var signals: [DispatchSourceSignal] = []

    init?(acknowledge: @escaping @MainActor () -> Void, open: @escaping @MainActor () -> NSWindow?) {
        guard let path = ProcessInfo.processInfo.environment["NAGENT_WORKER_GUI_TRACE"] else { return nil }
        directory = URL(fileURLWithPath: path)
        Foundation.signal(SIGUSR1, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        source.setEventHandler { [directory] in
            MainActor.assumeIsolated {
                guard let window = open() else { return }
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
        let url = directory.appendingPathComponent("trace.log")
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
