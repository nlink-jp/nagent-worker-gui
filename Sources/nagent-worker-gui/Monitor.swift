import AppKit
import Combine
import Foundation
import NagentClient
import NagentWorkerCore

/// Holds the clock and makes the reads (detailed design §5). What to read,
/// and what it means, is decided in Core.
@MainActor
final class Monitor: ObservableObject {
    @Published private(set) var assessment: Assessment
    @Published private(set) var overview: Overview?
    @Published private(set) var ledger: LedgerList?
    /// When an overview was last read, for the unreadable state.
    @Published private(set) var lastRead: Date?
    @Published private(set) var waking = false
    /// The worker's heartbeat is still that of before the sleep until then.
    private var wakeReadAt = 0.0
    @Published private(set) var history: History
    @Published private(set) var chosenPlace: String?

    struct History: Equatable {
        var day: Date
        var events: [Event] = []
        var record: String?
        var truncated = false
        var failure: NagentFailure?
        var loaded = false
    }

    let calendar = Calendar.autoupdatingCurrent
    let wording: Wording

    private let client: NagentClient
    private let defaults: UserDefaults
    private var acknowledgements: Acknowledgements
    private var reading: AssessmentInput.OverviewReading = .none(nil)
    private var notRespondingBefore = false
    private var held = AssessmentInput.Ledger()
    private var ledgerPlan = LedgerPlan()
    private var missedPlan: MissedPlan

    private var overviewTimer: Timer?
    private var ageTimer: Timer?
    private var readingOverview = false
    private var readAgain = false
    /// Moves when what is being read is no longer wanted: after waking, and
    /// after another nagent was chosen.
    private var generation = 0
    private var lastReadAwake: Double?
    private var displayOff = false
    private var activity: NSObjectProtocol?

    #if DEBUG
    var onRead: (() -> Void)?
    #endif

    private var panelOpen = false
    private var historyMark: String?
    private var readingHistory = false
    private var historyAgain = false
    private var historyFailures = 0

    private var notifier: Notifier
    @Published private(set) var notificationsEnabled: Bool
    /// Set by the app once macOS can show a notice: shows it, replacing the
    /// last of its kind. Until then nothing counts as told.
    var notify: ((Notice) -> Void)?

    private enum Key {
        static let baseline = "baseline", acknowledged = "acknowledged", place = "nagentPath"
        static let notified = "notified", notifications = "notificationsEnabled"
    }

    init(client: NagentClient, defaults: UserDefaults, wording: Wording) {
        self.client = client
        self.defaults = defaults
        self.wording = wording
        let now = Date()
        let acknowledgements = Acknowledgements(storedBaseline: defaults.object(forKey: Key.baseline) as? Date,
                                                storedEvents: defaults.data(forKey: Key.acknowledged), now: now)
        self.acknowledgements = acknowledgements
        defaults.set(acknowledgements.baseline, forKey: Key.baseline)
        chosenPlace = defaults.string(forKey: Key.place)
        notifier = Notifier(stored: defaults.data(forKey: Key.notified))
        notificationsEnabled = defaults.object(forKey: Key.notifications) as? Bool ?? true
        missedPlan = MissedPlan(baseline: acknowledgements.baseline, now: now, calendar: .autoupdatingCurrent)
        history = History(day: Calendar.autoupdatingCurrent.startOfDay(for: now))
        assessment = assess(AssessmentInput(overview: .none(nil), ledger: .init(), missed: .init(), acknowledgements: acknowledgements, now: now))
    }

    // MARK: - Clock

    /// Seconds awake; sleep does not count.
    private var awake: Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }

    func start() {
        // Without this App Nap thins the timers out and an old state stays on
        // the screen. The Mac may still sleep.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Reading the worker's state")
        let center = NSWorkspace.shared.notificationCenter
        observe(center, NSWorkspace.didWakeNotification) { $0.wokeUp() }
        observe(center, NSWorkspace.screensDidSleepNotification) { $0.displayOff = true }
        observe(center, NSWorkspace.screensDidWakeNotification) { m in
            m.displayOff = false
            // Right after sleep the read waits (§5.3).
            if !m.waking { m.readOverview() }
        }
        ageTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkAge() }
        }
        readOverview()
    }

    func stop() {
        overviewTimer?.invalidate()
        ageTimer?.invalidate()
        client.stopReads()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ action: @escaping @MainActor (Monitor) -> Void) {
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { action(self) } }
        }
    }

    private func wokeUp() {
        generation += 1
        waking = true
        wakeReadAt = awake + Timing.afterWake
        reading = .aged
        overview = nil
        reassess()
        schedule(after: Timing.afterWake)
    }

    private func checkAge() {
        guard case .current = reading, let lastReadAwake,
              awake - lastReadAwake > Timing.agedAfter(displayOff: displayOff) else { return }
        reading = .aged
        overview = nil
        reassess()
        readOverview()
    }

    private func schedule(after seconds: Double) {
        overviewTimer?.invalidate()
        let timer = Timer(timeInterval: max(0.01, seconds), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.readOverview() }
        }
        RunLoop.main.add(timer, forMode: .common)
        overviewTimer = timer
    }

    // MARK: - Overview

    func readOverview() {
        // The timer set on waking comes at that time.
        if waking, awake < wakeReadAt - 0.05 { return }
        guard !readingOverview else {
            readAgain = true
            return
        }
        readingOverview = true
        #if DEBUG
        onRead?()
        #endif
        // From start to start.
        schedule(after: Timing.interval(displayOff: displayOff))
        let started = generation, place = chosenPlace
        Task {
            let result = await client.overview(chosen: place)
            readingOverview = false
            if started == generation { overviewRead(result) }
            if readAgain {
                readAgain = false
                readOverview()
            }
        }
    }

    private func overviewRead(_ result: Result<Overview, NagentFailure>) {
        waking = false
        switch result {
        case .failure(let failure):
            reading = .none(failure)
            overview = nil
        case .success(let o):
            notRespondingBefore = overview.map(isUnresponsiveByHand) ?? false
            reading = .current(o)
            if overview != o { overview = o }
            lastRead = Date()
            lastReadAwake = awake
            ledgerPlan.overviewRead(o, held: held.list, at: awake)
            missedPlan.overviewRead(eventsChangedAt: o.worker.eventsChangedAt?.text)
            readLedger()
            readMissed()
            readHistoryIfMoved()
        }
        reassess()
    }

    private func reassess() {
        let now = Date()
        held.refreshing = ledgerPlan.isRefreshing(at: awake)
        let input = AssessmentInput(overview: reading, notRespondingBefore: notRespondingBefore, ledger: held,
                                    missed: missedPlan.reading(now: now, calendar: calendar),
                                    acknowledgements: acknowledgements, now: now)
        let next = assess(input)
        if next != assessment { assessment = next }

        guard let notify else { return }
        let before = notifier.stored
        let notices = notifier.plan(NoticeMaterial(input, next), enabled: notificationsEnabled, now: now, awake: awake)
        // Kept first: a notice that is lost is better than one at every launch.
        if notifier.stored != before { defaults.set(notifier.stored, forKey: Key.notified) }
        notices.forEach(notify)
    }

    // MARK: - Ledger and missed schedules

    private func readLedger() {
        guard ledgerPlan.start(at: awake) else { return }
        let place = chosenPlace
        Task {
            var next = AssessmentInput.Ledger()
            var ok = false
            switch await client.ledger(chosen: place) {
            case .failure(let failure):
                next = held
                next.failure = failure
            case .success(let list):
                next.list = list
                ok = true
                if list.omitted.hasSome("failed") {
                    switch await client.failedEntries(chosen: place) {
                    case .success(let failed): next.failed = failed
                    case .failure(let failure):
                        next.failure = failure
                        ok = false
                    }
                }
            }
            // The plan is another one once another nagent was chosen.
            guard place == chosenPlace else { return }
            held = next
            if ledger != next.list { ledger = next.list }
            ledgerPlan.finished(ok: ok, matches: next.list?.changed == overview?.ledger?.changed, at: awake)
            reassess()
            readLedger()
        }
    }

    private func readMissed() {
        guard let request = missedPlan.start(at: awake, wall: Date(), calendar: calendar) else { return }
        let place = chosenPlace
        Task {
            let result = await client.events(since: request.since, until: request.until, chosen: place)
            guard place == chosenPlace else { return }
            missedPlan.finished(result, at: awake)
            missedPlan.prune(now: Date())
            reassess()
            readMissed()
        }
    }

    // MARK: - Panel

    func panelOpened() {
        panelOpen = true
        history = History(day: calendar.startOfDay(for: Date()))
        ledgerPlan.want(.panelOpened)
        readLedger()
        readHistory()
        readOverview()
    }

    func panelClosed() { panelOpen = false }

    /// The days that can be shown: 30 back from today.
    func dayBeside(_ offset: Int) -> Date? {
        let today = calendar.startOfDay(for: Date())
        guard let next = calendar.date(byAdding: .day, value: offset, to: history.day).map(calendar.startOfDay),
              let oldest = calendar.date(byAdding: .day, value: -Int(missedKeptDays), to: today),
              next <= today, next >= oldest else { return nil }
        return next
    }

    func showToday() { show(day: calendar.startOfDay(for: Date())) }

    func show(day: Date) {
        history = History(day: day)
        readHistory()
    }

    private func readHistoryIfMoved() {
        guard panelOpen, calendar.isDateInToday(history.day), let o = overview else { return }
        let mark = "\(o.worker.eventsChangedAt?.text ?? "")|\(o.ledger?.changed ?? "")"
        if mark != historyMark, historyMark != nil { readHistory() }
        historyMark = mark
    }

    private func readHistory(before end: String? = nil) {
        guard !readingHistory else {
            historyAgain = true
            return
        }
        readingHistory = true
        let day = history.day, place = chosenPlace
        let until = daySpans(from: day, to: day, calendar)[0].1
        Task {
            let result = await client.events(since: Timestamp.argument(day), until: end ?? Timestamp.argument(until), chosen: place)
            readingHistory = false
            if day == history.day, place == chosenPlace {
                var next = history
                next.loaded = true
                switch result {
                case .failure(let failure):
                    next.failure = failure
                    retryHistory(before: end)
                case .success(let list):
                    historyFailures = 0
                    next.failure = nil
                    let new = Set(list.events.map(\.id))
                    if end != nil {
                        next.events = list.events + next.events.filter { !new.contains($0.id) }
                        next.truncated = list.truncated
                    } else {
                        // Rows read further back stay when today is read again.
                        let first = list.events.first?.at.date
                        let earlier = list.truncated ? next.events.filter { e in !new.contains(e.id) && first.map { e.at.date <= $0 } ?? false } : []
                        next.events = earlier + list.events
                        next.truncated = earlier.isEmpty ? list.truncated : next.truncated
                    }
                    next.record = list.days.first?.record
                }
                if next != history { history = next }
            }
            if historyAgain {
                historyAgain = false
                if panelOpen { readHistory() }
            }
        }
    }

    private func retryHistory(before end: String?) {
        historyFailures += 1
        let day = history.day, failures = historyFailures
        Task {
            try? await Task.sleep(for: .seconds(Timing.retryDelay(failures: failures)))
            // Nothing else was read since, and it is still looked at.
            if panelOpen, day == history.day, failures == historyFailures, history.failure != nil { readHistory(before: end) }
        }
    }

    func readFurtherBack() {
        if let first = history.events.first { readHistory(before: first.at.text) }
    }

    func acknowledge(_ past: [PastEvent]) {
        acknowledgements.acknowledge(past, now: Date())
        defaults.set(acknowledgements.stored, forKey: Key.acknowledged)
        reassess()
    }

    // MARK: - Actions

    func detail(_ id: EntryID) async -> Result<EntryDetail, NagentFailure> { await client.detail(id, chosen: chosenPlace) }

    func freshOverview() async -> Result<Overview, NagentFailure> { await client.overview(chosen: chosenPlace) }

    func send(_ operation: NagentOperation) async -> ActionAnswer {
        let answer = await client.send(operation, chosen: chosenPlace)
        ledgerPlan.want(.actionDone)
        readLedger()
        readOverview()
        return answer
    }

    // MARK: - Settings

    func setNotifications(_ on: Bool) {
        notificationsEnabled = on
        defaults.set(on, forKey: Key.notifications)
    }

    /// Takes another nagent, once it has said that it is one.
    func choose(place: String) async -> NagentFailure? {
        switch await client.read(.version, chosen: place) {
        case .failure(let failure): return failure
        case .success(let data):
            guard String(decoding: data, as: UTF8.self).hasPrefix("nagent version v") else {
                return .unreadable(wording.text("nagent ではない", "not nagent"))
            }
            set(place: place)
            return nil
        }
    }

    func useDefaultPlace() { set(place: nil) }

    private func set(place: String?) {
        chosenPlace = place
        defaults.set(place, forKey: Key.place)
        generation += 1
        held = .init()
        ledger = nil
        overview = nil
        reading = .none(nil)
        let now = Date()
        ledgerPlan = LedgerPlan()
        missedPlan = MissedPlan(baseline: acknowledgements.baseline, now: now, calendar: calendar)
        reassess()
        readOverview()
        if panelOpen { show(day: calendar.startOfDay(for: now)) }
    }

    /// The nagent in use, and its version.
    func nagentInUse() async -> (place: String, version: NagentVersion?)? {
        guard let place = NagentClient.locate(chosen: chosenPlace) else { return nil }
        let answer = await client.read(.version, chosen: chosenPlace)
        return (place, (try? answer.get()).flatMap(NagentVersion.init(answer:)))
    }
}
