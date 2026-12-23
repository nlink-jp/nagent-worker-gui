import AppKit
import Combine
import NagentWorkerCore

/// The panel's page, and the one operation at a time (detailed design §6.2).
/// It outlives the panel: an answer can come while the panel is closed.
@MainActor
final class ActionCenter: ObservableObject {
    enum Page: Equatable { case list, settings, entry(EntryID), worker }
    enum Loaded<T> { case reading, failed(NagentFailure), read(T) }

    /// The task an operation is about; nil for the worker.
    struct About: Equatable {
        let id: EntryID
        let name: String
    }

    struct Answer: Equatable {
        let action: Action
        let about: About?
        let answer: ActionAnswer
    }

    @Published private(set) var page = Page.list
    @Published private(set) var detail = Loaded<EntryDetail.Entry>.reading
    @Published private(set) var worker = Loaded<Overview>.reading
    @Published private(set) var confirming: Action?
    @Published private(set) var sending: Action?
    @Published private(set) var sendingAbout: About?
    /// The page has just changed after an operation. Another button may stand
    /// where the last one was: a second click must not press it.
    @Published private(set) var settling = false
    /// The answer has taken more than five seconds.
    @Published private(set) var slow = false
    @Published private(set) var answer: Answer?
    /// While a window for choosing a file is open, a click outside the panel
    /// does not close it.
    @Published var choosing = false

    /// Called when an operation has ended, for a quit that waits for it.
    var ended: (() -> Void)?
    #if DEBUG
    var onAnswer: ((Answer) -> Void)?
    #endif

    /// What was on the screen when the action was chosen. A read that ends
    /// while the question is shown must not take its place.
    private enum Seen { case entry(About, SeenEntry), worker(SeenWorker) }
    private var seen: Seen?

    private let monitor: Monitor
    private var panelOpen = false
    /// Moves with the page: a read for a page left behind is dropped.
    private var visit = 0

    init(monitor: Monitor) { self.monitor = monitor }

    // MARK: - Pages

    func panelOpened() {
        panelOpen = true
        show(.list)
    }

    func panelClosed() {
        panelOpen = false
        answer = nil
        show(.list)
    }

    func show(_ next: Page) {
        visit += 1
        confirming = nil
        settling = false
        page = next
        load(reset: true)
    }

    func open(_ id: String?) {
        if let id = id.flatMap(EntryID.init) { show(.entry(id)) }
    }

    /// Esc and the back button. False when there is nothing to go back to.
    func back() -> Bool {
        if confirming != nil {
            confirming = nil
            return true
        }
        guard page != .list else { return false }
        show(.list)
        return true
    }

    private func load(reset: Bool) {
        let started = visit
        switch page {
        case .list, .settings: break
        case .entry(let id):
            if reset { detail = .reading }
            Task {
                let result = await monitor.detail(id)
                guard started == visit else { return }
                switch result {
                case .success(let d): detail = .read(d.entry)
                case .failure(let failure): detail = .failed(failure)
                }
                settle(started)
            }
        case .worker:
            if reset { worker = .reading }
            Task {
                let result = await monitor.freshOverview()
                guard started == visit else { return }
                switch result {
                case .success(let o): worker = .read(o)
                case .failure(let failure): worker = .failed(failure)
                }
                settle(started)
            }
        }
    }

    /// Longer than a double click can take.
    static let settlingTime = 1.0

    private func settle(_ started: Int) {
        guard settling else { return }
        Task {
            try? await Task.sleep(for: .seconds(Self.settlingTime))
            if started == visit { settling = false }
        }
    }

    // MARK: - Operations

    func choose(_ action: Action) {
        guard sending == nil, !settling else { return }
        switch (page, detail, worker) {
        case (.entry(let id), .read(let e), _): seen = .entry(About(id: id, name: entryName(e.summary, monitor.wording)), SeenEntry(e))
        case (.worker, _, .read(let o)): seen = .worker(SeenWorker(o))
        default: return
        }
        answer = nil
        if action.needsConfirmation { confirming = action } else { perform(action) }
    }

    func doNot() { confirming = nil }

    func confirm() {
        if let action = confirming { perform(action) }
    }

    private func perform(_ action: Action) {
        guard sending == nil, let seen else { return }
        switch seen {
        case .entry(let about, let seen):
            run(action, about) { [monitor] in
                switch await monitor.detail(about.id) {
                case .failure(let failure): return .notReread(failure)
                case .success(let now):
                    guard SeenEntry(now.entry) == seen, let operation = NagentOperation(action, on: now.entry) else { return .changedSinceSeen }
                    return await monitor.send(operation)
                }
            }
        case .worker(let seen):
            run(action, nil) { [monitor] in
                switch await monitor.freshOverview() {
                case .failure(let failure): return .notReread(failure)
                case .success(let now):
                    guard SeenWorker(now) == seen, let operation = NagentOperation(action, on: now) else { return .changedSinceSeen }
                    return await monitor.send(operation)
                }
            }
        }
    }

    private func run(_ action: Action, _ about: About?, _ work: @escaping @MainActor () async -> ActionAnswer) {
        confirming = nil
        sending = action
        sendingAbout = about
        slow = false
        let started = visit
        let clock = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { slow = true }
        }
        Task {
            let result = await work()
            clock.cancel()
            sending = nil
            slow = false
            let new = Answer(action: action, about: about, answer: result)
            // An acceptance that nobody was waiting for is shown by the state itself.
            if panelOpen || result.needsAttention { answer = new }
            #if DEBUG
            onAnswer?(new)
            #endif
            // What is shown after an operation is what nagent says now.
            if started == visit {
                settling = true
                load(reset: false)
            }
            ended?()
        }
    }
}
