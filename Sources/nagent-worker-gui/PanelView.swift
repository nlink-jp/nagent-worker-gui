import NagentWorkerCore
import SwiftUI

/// The panel (detailed design §7.2). It draws what Core has judged and takes
/// no keyboard focus, so that a stray Space does nothing.
struct PanelView: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var center: ActionCenter

    var body: some View {
        VStack(spacing: 0) {
            switch center.page {
            case .settings: SettingsView(monitor: monitor, center: center)
            case .entry(let id): EntryView(center: center, w: monitor.wording, chosenPlace: monitor.chosenPlace).id(id)
            case .worker: WorkerView(center: center, w: monitor.wording)
            case .list:
                VStack(spacing: 0) {
                    Header(monitor: monitor, center: center)
                    Divider()
                    GeometryReader { space in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 18) {
                                AttentionSection(monitor: monitor)
                                RunningSection(monitor: monitor)
                                WaitingSection(monitor: monitor)
                                HistorySection(monitor: monitor)
                                NotesSection(monitor: monitor)
                            }
                            .padding(14)
                            // As wide with a scroll bar as without one: the
                            // arrows of the history must not move with the day.
                            .frame(width: max(0, space.size.width - scrollBarWidth), alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    AnswerBar(center: center, w: monitor.wording)
                    Divider()
                    Footer(center: center, w: monitor.wording)
                }
                .environment(\.openEntry, center.open)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
    }
}

private struct OpenEntry: EnvironmentKey {
    static let defaultValue: (@MainActor (String?) -> Void)? = nil
}

extension EnvironmentValues {
    /// Shows an entry's page; rows of the list use it.
    var openEntry: (@MainActor (String?) -> Void)? {
        get { self[OpenEntry.self] }
        set { self[OpenEntry.self] = newValue }
    }
}

/// The room a scroll bar takes from the content, by the user's setting.
@MainActor private var scrollBarWidth: CGFloat {
    NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
}

// MARK: - Pieces

struct PanelButton: View {
    let title: String
    var symbol: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if let symbol { Label(title, systemImage: symbol) } else { Text(verbatim: title) }
        }
        .focusable(false)
        .controlSize(.small)
        .fixedSize()
    }
}

struct SymbolButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 20, height: 20).contentShape(Rectangle()) }
            .buttonStyle(.borderless)
            .focusable(false)
            .help(help)
            .accessibilityLabel(help)
    }
}

struct SectionTitle: View {
    let title: String

    var body: some View {
        Text(verbatim: title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }
}

/// What, and below it, smaller, the rest.
struct Row<Trailing: View>: View {
    let title: String
    var details: [String?] = []
    var time: String?
    /// The entry the row is about: a click on the row opens it.
    var entry: String?
    @ViewBuilder var trailing: Trailing
    @Environment(\.openEntry) private var openEntry

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if let entry, let openEntry {
                Button { openEntry(entry) } label: { words.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .focusable(false)
            } else {
                words.textSelection(.enabled)
            }
            trailing.layoutPriority(1)
        }
    }

    private var words: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(details.compactMap { $0 }.filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let time { Text(verbatim: time).font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize() }
        }
    }
}

extension Row where Trailing == EmptyView {
    init(title: String, details: [String?] = [], time: String? = nil, entry: String? = nil) {
        self.init(title: title, details: details, time: time, entry: entry) { EmptyView() }
    }
}

private struct Header: View {
    @ObservedObject var monitor: Monitor
    let center: ActionCenter

    var body: some View {
        let w = monitor.wording, a = monitor.assessment
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: Symbols.menuBar(a.state))
                .font(.title2)
                .foregroundStyle(a.state == .problem ? Color.orange : Color.primary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: monitor.waking ? w.text("読み直している", "Reading again") : w.state(a.state)).font(.headline)
                ForEach(Array(lines(w, a).enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let action = monitor.overview.flatMap({ workerActions($0).first }) {
                PanelButton(title: action == .pause ? w.text("一時停止…", "Pause…") : w.text("再開…", "Resume…")) { center.show(.worker) }
            }
        }
        .padding(14)
    }

    private func lines(_ w: Wording, _ a: Assessment) -> [String] {
        if a.state == .unreadable {
            var out: [String] = []
            if let failure = a.failure {
                let advice = w.failure(failure)
                out += [advice.what, advice.next].compactMap { $0 }
            }
            if let last = monitor.lastRead {
                out.append(w.text("最後に読めたのは \(w.when(last, now: Date()))", "Last read at \(w.when(last, now: Date()))"))
            }
            return out
        }
        var out = a.partial.map(w.partial)
        if a.partial.contains(.ledgerNotRead(.timedOut)) { out.append(w.permissionHint) }
        if let stopped = a.stopped { out.append(w.stopped(stopped)) }
        if a.nothingToRun { out.append(w.text("動かす手順書が無い", "There is no runbook to run")) }
        return out
    }
}

private struct Footer: View {
    let center: ActionCenter
    let w: Wording

    var body: some View {
        HStack {
            Text(verbatim: "NagentWorker \(appVersion)").font(.caption).foregroundStyle(.secondary)
            Spacer()
            SymbolButton(symbol: Symbols.settings, help: w.text("設定", "Settings")) { center.show(.settings) }
            SymbolButton(symbol: Symbols.quit, help: w.text("NagentWorker を終了（worker は動き続ける）", "Quit NagentWorker (the worker keeps running)")) {
                NSApp.terminate(nil)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

// MARK: - Problems and decisions

private struct AttentionSection: View {
    @ObservedObject var monitor: Monitor
    @State private var opened = Set<String>()

    var body: some View {
        let w = monitor.wording, a = monitor.assessment
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: w.text("異常と判断待ち", "Problems and decisions"))
            if a.problems.isEmpty && a.waiting.isEmpty {
                Text(verbatim: a.state == .unreadable || !a.partial.isEmpty || a.waitingCount != 0
                    ? w.text("分かっているものは無い", "None that are known") : w.text("なし", "None"))
                    .foregroundStyle(.secondary)
            }
            ForEach(grouped(a.problems)) { group in
                GroupRow(monitor: monitor, group: group, symbol: Symbols.problem, opened: $opened)
            }
            ForEach(a.waiting) { item in
                ItemRow(monitor: monitor, item: item, symbol: Symbols.waiting)
            }
        }
    }
}

private struct GroupRow: View {
    @ObservedObject var monitor: Monitor
    let group: ItemGroup
    let symbol: String
    @Binding var opened: Set<String>

    var body: some View {
        if group.items.count == 1 {
            ItemRow(monitor: monitor, item: group.items[0], symbol: symbol)
        } else {
            let w = monitor.wording, advice = w.group(group), isOpen = opened.contains(group.id)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Mark(symbol: symbol)
                    Row(title: advice.what, details: [advice.next], time: group.items[0].since.map { w.when($0, now: Date()) }) {
                        AcknowledgeButton(monitor: monitor, past: group.past)
                    }
                }
                Button {
                    if isOpen { opened.remove(group.id) } else { opened.insert(group.id) }
                } label: {
                    Label(isOpen ? w.text("閉じる", "Hide") : w.text("1 件ずつ見る", "Show each"), systemImage: isOpen ? Symbols.open : Symbols.closed)
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .focusable(false)
                .padding(.leading, 26)
                if isOpen {
                    ForEach(group.items) { ItemRow(monitor: monitor, item: $0, symbol: nil).padding(.leading, 26) }
                }
            }
        }
    }
}

private struct Mark: View {
    let symbol: String

    var body: some View {
        Image(systemName: symbol)
            .foregroundStyle(symbol == Symbols.problem ? Color.orange : Color.accentColor)
            .frame(width: 18)
            .accessibilityHidden(true)
    }
}

private struct AcknowledgeButton: View {
    let monitor: Monitor
    let past: [PastEvent]

    var body: some View {
        if !past.isEmpty {
            PanelButton(title: monitor.wording.text("確認した", "Acknowledge")) { monitor.acknowledge(past) }
        }
    }
}

private struct ItemRow: View {
    @ObservedObject var monitor: Monitor
    let item: Item
    let symbol: String?
    @State private var copied = false

    var body: some View {
        let w = monitor.wording, advice = w.item(item)
        HStack(alignment: .top, spacing: 8) {
            if let symbol { Mark(symbol: symbol) }
            Row(title: advice.what, details: subject(w) + [advice.next], time: item.since.map { w.when($0, now: Date()) }, entry: entry) {
                AcknowledgeButton(monitor: monitor, past: item.past.map { [$0] } ?? [])
                if let command {
                    PanelButton(title: copied ? w.text("コピーした", "Copied") : w.text("コマンドをコピー", "Copy command"), symbol: Symbols.copy) {
                        NSPasteboard.general.clearContents()
                        copied = NSPasteboard.general.setString(command, forType: .string)
                    }
                    .help(command)
                }
            }
        }
    }

    private var entry: String? {
        switch item.kind {
        case .failure(let e), .task(let e): return e.id
        default: return nil
        }
    }

    private var command: String? {
        guard case .condition(let c) = item.kind, c.code == "runbook_unconfirmed" else { return nil }
        return confirmCommand(runbook: c.subject?.name, chosen: monitor.chosenPlace)
    }

    /// What it is about: a runbook and a title, or what an error says.
    private func subject(_ w: Wording) -> [String?] {
        switch item.kind {
        case .failure(let e), .task(let e): return [entryName(e, w)]
        case .condition(let c): return [failures(c, w), c.detail?.oneLine]
        case .runbookSetOnDisk(let text): return [text.oneLine]
        case .missed(let e):
            guard let to = e.to.flatMap(Timestamp.init)?.date else { return [] }
            if let from = e.from.flatMap(Timestamp.init)?.date, from != to {
                return [w.text("予定は \(w.moment(from)) から \(w.moment(to)) まで", "They were due \(w.moment(from)) to \(w.moment(to))")]
            }
            return [w.text("予定は \(w.moment(to))", "It was due \(w.moment(to))")]
        case .workerNotResponding, .workerNotRunning: return []
        }
    }

    private func failures(_ c: Condition, _ w: Wording) -> String? {
        c.values?.failures?.map { f in
            [f.at.map { w.when($0.date, now: Date()) }, w.reason(f.reason)].compactMap { $0 }.joined(separator: " ")
        }.joined(separator: "\n")
    }
}

/// A task that a call or a schedule put in has no title.
func entryName(_ e: LedgerEntry, _ w: Wording) -> String {
    let title = e.title?.oneLine ?? {
        switch e.trigger {
        case "external": return w.text("外からの呼びかけ", "a call from outside")
        case "time": return w.text("予定の時刻のタスク", "a scheduled task")
        default: return w.text("題なし", "no title")
        }
    }()
    return "\(e.runbook ?? "?")：\(title)".replacingOccurrences(of: "：", with: w.text("：", ": "))
}

// MARK: - The running item

private struct RunningSection: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        let w = monitor.wording
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: w.text("実行中", "Running"))
            if let run = monitor.overview?.running {
                Row(title: name(run, w), details: [use(run, w)], entry: run.entryID)
                if let started = run.startedAt?.date {
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(verbatim: w.text("経過 ", "Elapsed ") + w.duration(context.date.timeIntervalSince(started)))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                calls(run, w)
            } else {
                Text(verbatim: monitor.overview == nil ? w.text("分からない", "Not known") : w.text("なし", "Nothing")).foregroundStyle(.secondary)
            }
        }
    }

    private func name(_ run: Overview.Running, _ w: Wording) -> String {
        if let e = monitor.ledger?.entries.first(where: { $0.id == run.entryID }) { return entryName(e, w) }
        return "\(run.runbook ?? "?")" + w.text("（\(w.runKind(run.kind))）", " (\(w.runKind(run.kind)))")
    }

    private func use(_ run: Overview.Running, _ w: Wording) -> String? {
        guard run.tokens != nil || run.cap != nil else { return nil }
        return w.text("トークン \(w.amount(run.tokens))/\(w.amount(run.cap))", "Tokens \(w.amount(run.tokens))/\(w.amount(run.cap))")
    }

    @ViewBuilder private func calls(_ run: Overview.Running, _ w: Wording) -> some View {
        if run.kind != "intake" {
            if let calls = run.toolCalls, let items = calls.items {
                let total = calls.total ?? items.count
                Text(verbatim: total > items.count
                    ? w.text("道具の呼び出し \(w.amount(total)) 回（新しい \(items.count) 回を表示）", "\(w.amount(total)) tool calls (the latest \(items.count) shown)")
                    : w.text("道具の呼び出し \(w.amount(total)) 回", "\(w.amount(total)) tool calls"))
                    .font(.caption).foregroundStyle(.secondary)
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(items.enumerated().reversed()), id: \.offset) { _, call in ToolRow(call: call, w: w) }
                }
            } else {
                Text(verbatim: w.text("道具の履歴は分からない", "The tool calls are not known")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ToolRow: View {
    let call: Overview.ToolCall
    let w: Wording

    var body: some View {
        HStack(spacing: 8) {
            Text(verbatim: call.tool ?? w.text("無い道具", "no such tool")).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: w.toolOutcome(call.outcome)).foregroundStyle(call.outcome == nil || call.outcome == "ok" ? .secondary : Color.orange)
            Group {
                if call.outcome == nil, let started = call.startedAt?.date {
                    TimelineView(.periodic(from: .now, by: 1)) { context in Text(verbatim: w.duration(context.date.timeIntervalSince(started))) }
                } else {
                    Text(verbatim: call.ms.map { $0 < 1000 ? "\($0) ms" : w.duration(Double($0) / 1000) } ?? "")
                }
            }
            .foregroundStyle(.secondary)
            .frame(width: 84, alignment: .trailing)
        }
        .font(.caption)
        .monospacedDigit()
    }
}

// MARK: - Waiting tasks and next schedules

private struct WaitingSection: View {
    @ObservedObject var monitor: Monitor
    @State private var showRecoverable = false

    var body: some View {
        let w = monitor.wording
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: w.text("待っているタスクと次の予定", "Waiting tasks and next schedules"))
            let entries = (monitor.ledger?.entries ?? []).filter {
                $0.state == "queued" || $0.waitingFor == "evaluator" || $0.waitingFor == "retry"
            }
            ForEach(entries) { e in
                Row(title: entryName(e, w), details: [waits(e, w)], time: w.when(e.ingestedAt.date, now: Date()), entry: e.id)
            }
            ForEach(Array((monitor.overview?.held ?? []).enumerated()), id: \.offset) { _, held in
                Row(title: "\(held.runbook ?? "?")" + w.text("：呼びかけ \(w.amount(held.calls)) 件を取り置いている", ": \(w.amount(held.calls)) calls held"),
                    details: [w.heldReason(held.reason)])
            }
            ForEach(Array((monitor.overview?.next ?? []).enumerated()), id: \.offset) { _, next in
                Row(title: next.schedule ?? "?", details: [w.text("次の予定", "Next time")], time: next.at.map { w.when($0.date, now: Date()) })
            }
            if monitor.overview == nil || monitor.ledger == nil 
                || (monitor.overview?.held == nil && monitor.overview?.next != nil) {
                Text(verbatim: w.text("分からない", "Not known")).foregroundStyle(.secondary)
            } else if entries.isEmpty && (monitor.overview?.held ?? []).isEmpty && (monitor.overview?.next ?? []).isEmpty {
                Text(verbatim: monitor.overview?.next == nil
                    ? w.text("待っているタスクは無い。予定は worker が答えないので分からない", "No task waits. Schedules are not known: the worker does not answer")
                    : w.text("なし", "Nothing")).foregroundStyle(.secondary)
            }
            if let today = monitor.overview?.today {
                Text(verbatim: [(w.text("トークン", "tokens"), today.tokens), (w.text("実行", "runs"), today.runs), (w.text("評価", "evaluations"), today.evaluations)]
                    .map { "\($0.0) \(w.amount($0.1?.used))/\(w.amount($0.1?.max))" }
                    .joined(separator: w.text("、", ", ")).withPrefix(w.text("今日：", "Today: ")))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            let recoverable = monitor.assessment.recoverable
            if !recoverable.isEmpty {
                Button { showRecoverable.toggle() } label: {
                    Label(w.text("覆し・再試行ができる項目（\(recoverable.count)）", "Can be overruled or retried (\(recoverable.count))"),
                          systemImage: showRecoverable ? Symbols.open : Symbols.closed).font(.caption)
                }
                .buttonStyle(.borderless)
                .focusable(false)
                if showRecoverable {
                    ForEach(recoverable) { e in
                        Row(title: entryName(e, w), details: [w.reason(e.lastReason)], time: e.finishedAt.map { w.when($0.date, now: Date()) }, entry: e.id)
                    }
                }
            }
        }
    }

    private func waits(_ e: LedgerEntry, _ w: Wording) -> String {
        switch e.waitingFor {
        case "evaluator": return w.text("評価を待っている", "Waits for evaluation")
        case "retry": return w.text("評価のやり直しを待っている", "Waits to be evaluated again")
        default: return w.text("実行を待っている", "Waits to run")
        }
    }
}

private extension String {
    func withPrefix(_ prefix: String) -> String { prefix + self }
}

// MARK: - History

private struct HistorySection: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        let w = monitor.wording, h = monitor.history
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 4) {
                SectionTitle(title: w.text("経過", "History"))
                Spacer()
                // Always there, so that the arrows never move.
                PanelButton(title: w.text("今日", "Today")) { monitor.showToday() }
                    .disabled(monitor.calendar.isDateInToday(h.day))
                step(-1, Symbols.back, w.text("前の日", "The day before"))
                Text(verbatim: w.date(h.day)).font(.callout).monospacedDigit().frame(width: 130)
                step(1, Symbols.forward, w.text("次の日", "The day after"))
            }
            let rows = timeline(h.events, runningID: monitor.overview?.running?.runID)
            if let failure = h.failure {
                Text(verbatim: w.failureLine(failure)).font(.caption).foregroundStyle(.orange)
            }
            if h.loaded, h.failure == nil {
                if let record = w.day(dayRecord(h.record, hasEvents: !h.events.isEmpty)) {
                    Text(verbatim: record).font(.caption).foregroundStyle(.secondary)
                } else if rows.isEmpty {
                    Text(verbatim: w.text("知らせることは起きていない", "Nothing to report")).font(.caption).foregroundStyle(.secondary)
                }
            } else if !h.loaded {
                Text(verbatim: w.text("読んでいる", "Reading")).font(.caption).foregroundStyle(.secondary)
            }
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: 10) {
                        Text(verbatim: w.clock(row.at)).font(.caption).foregroundStyle(.secondary).monospacedDigit().frame(width: 38, alignment: .leading)
                        Row(title: w.timelineTitle(row), details: [title(row), w.timelineDetail(row)], entry: row.entryID)
                    }
                }
            }
            if h.truncated { PanelButton(title: w.text("さらに前を読む", "Read further back")) { monitor.readFurtherBack() } }
        }
    }

    @ViewBuilder private func step(_ offset: Int, _ symbol: String, _ help: String) -> some View {
        let day = monitor.dayBeside(offset)
        SymbolButton(symbol: symbol, help: help) { if let day { monitor.show(day: day) } }.disabled(day == nil)
    }

    private func title(_ row: TimelineRow) -> String? {
        guard let id = row.entryID else { return nil }
        return monitor.ledger?.entries.first { $0.id == id }?.title?.oneLine ?? {
            if case .decision = row.kind { return id }
            return nil
        }()
    }
}

private struct NotesSection: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        let w = monitor.wording, notes = monitor.assessment.notes
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: w.text("補足", "Notes"))
                ForEach(Array(notes.enumerated()), id: \.offset) { _, note in
                    Quiet(text: w.note(note))
                    if let detail = note.detail { Quiet(text: detail.oneLine).padding(.leading, 12) }
                }
            }
        }
    }
}
