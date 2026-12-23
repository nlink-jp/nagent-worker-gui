import NagentWorkerCore
import SwiftUI

/// An entry, whole, with what can be done about it (detailed design §6.4).
struct EntryView: View {
    @ObservedObject var center: ActionCenter
    let w: Wording
    let chosenPlace: String?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(center: center, title: w.text("タスクの詳細", "Task"), w: w)
            Divider()
            switch center.detail {
            case .reading:
                Message(text: w.text("読んでいる", "Reading"))
                AnswerBar(center: center, w: w)
            case .failed(let failure):
                Message(text: w.failureLine(failure))
                AnswerBar(center: center, w: w)
            case .read(let e):
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) { content(e) }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                AnswerBar(center: center, w: w)
                Divider()
                Choices(center: center, w: w, actions: actions(for: e.summary), blocks: approvalBlocks(e),
                        confirm: confirmCommand(runbook: e.summary.runbook, chosen: chosenPlace),
                        invisible: invisibleCount(e), running: e.summary.state == "running")
            }
        }
    }

    @ViewBuilder private func content(_ e: EntryDetail.Entry) -> some View {
        let s = e.summary
        Facts(rows: [
            (w.text("手順書", "Runbook"), s.runbook),
            (w.text("状態", "State"), [w.entryState(s.state), s.waitingFor == "operator" ? w.why(s.why) : s.lastReason.map { w.reason($0) }]
                .compactMap { $0 }.joined(separator: w.text("：", ": "))),
            (w.text("入った時刻", "Came in"), w.moment(s.ingestedAt.date)),
            (w.text("試行", "Attempts"), "\(w.amount(s.attempts))/\(w.amount(s.maxAttempts))"),
        ])
        if s.overrulable == true { evaluations(e, first: true) }
        if let result = e.lastResult {
            Foreign(title: w.text("最後の結果：", "Last result: ") + (result.status.map { w.entryState($0) } ?? "?"), text: result.summary, w: w)
        }
        Foreign(title: w.text("題", "Title"), text: s.title, w: w, missing: w.text("題なし", "No title"))
        Foreign(title: w.text("全文", "Full text"), text: e.body, w: w)
        if let inputs = e.inputs {
            ForEach(inputs.keys.sorted(), id: \.self) { name in
                Foreign(title: w.text("入力 ", "Input ") + ForeignText(untrusted: name, from: "caller").oneLine, text: inputs[name], w: w)
            }
        } else {
            Foreign(title: w.text("入力", "Inputs"), text: nil, w: w)
        }
        if s.foundBy != nil { Foreign(title: w.text("見つけた元", "Found by"), text: s.foundBy, w: w) }
        if e.key != nil { Foreign(title: w.text("元の目印", "Its key"), text: e.key, w: w) }
        if s.overrulable != true { evaluations(e, first: false) }
        destinations(e)
        if let error = e.runbookError { Foreign(title: w.text("手順書セットが読めない", "The runbook set does not load"), text: error, w: w) }
        Foreign(title: w.text("手順書の全文", "The runbook's text"), text: e.runbookNow?.text, w: w)
        history(e)
    }

    @ViewBuilder private func evaluations(_ e: EntryDetail.Entry, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: w.text("評価器の判定", "The evaluators' verdicts"))
            if let all = e.evaluations {
                if all.isEmpty { Quiet(text: w.text("なし", "None")) } else { Quiet(text: w.evaluatorWarning) }
                // For an overruling, what spoke against it comes first.
                let against = all.filter { $0.verdict != "approved" }, others = all.filter { $0.verdict == "approved" }
                ForEach(Array((first ? against + others : all).enumerated()), id: \.offset) { _, v in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: [v.by, w.verdict(v.verdict), v.code == "none" ? nil : v.code].compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(v.verdict == "approved" ? Color.primary : Color.orange)
                        if let model = v.model { Quiet(text: ForeignText(untrusted: model, from: "nagent").oneLine) }
                        ForEach(Array([v.reason, v.problem].compactMap { $0 }.enumerated()), id: \.offset) { _, t in Lines(text: t, w: w) }
                    }
                }
            } else {
                Quiet(text: w.text("分からない", "Not known"))
            }
        }
    }

    @ViewBuilder private func destinations(_ e: EntryDetail.Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title: w.text("モデルの送り先", "Where models send data"))
            if let models = e.runbookNow?.models {
                ForEach(Array(models.enumerated()), id: \.offset) { _, m in
                    Text(verbatim: ForeignText(untrusted: [m.use, m.kind, m.model, m.project, m.location, m.bucket, m.origin].compactMap { $0 }.joined(separator: " · "),
                                               from: "nagent").oneLine)
                        .font(.caption).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Quiet(text: w.text("分からない", "Not known"))
            }
        }
    }

    @ViewBuilder private func history(_ e: EntryDetail.Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionTitle(title: w.text("状態の移り変わり", "What happened to it"))
            ForEach(Array(e.history.enumerated()), id: \.offset) { _, move in
                Text(verbatim: [move.at.map { w.moment($0.date) }, move.to.map(w.entryState), move.reason.map { w.reason($0) }].compactMap { $0 }.joined(separator: "  "))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Pause and resume, on what the worker says now.
struct WorkerView: View {
    @ObservedObject var center: ActionCenter
    let w: Wording

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(center: center, title: w.text("worker の一時停止と再開", "Pause or resume the worker"), w: w)
            Divider()
            switch center.worker {
            case .reading:
                Message(text: w.text("読んでいる", "Reading"))
                AnswerBar(center: center, w: w)
            case .failed(let failure):
                Message(text: w.failureLine(failure))
                AnswerBar(center: center, w: w)
            case .read(let o):
                let offered = workerActions(o)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if offered.contains(.resume) { breakers(o) }
                        if offered.contains(.pause) {
                            Text(verbatim: w.actionHint(.pause, running: o.running != nil) ?? "").fixedSize(horizontal: false, vertical: true)
                            SectionTitle(title: w.text("いま動いているもの", "Running now"))
                            if let run = o.running {
                                Row(title: run.runbook ?? "?", details: [run.startedAt.map { w.text("経過 ", "Elapsed ") + w.duration(o.at.date.timeIntervalSince($0.date)) }])
                            } else {
                                Quiet(text: w.text("なし", "Nothing"))
                            }
                        }
                        if offered.isEmpty { Text(verbatim: w.text("いまできる操作は無い", "There is nothing to do now")) }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                AnswerBar(center: center, w: w)
                Divider()
                Choices(center: center, w: w, actions: offered)
            }
        }
    }

    @ViewBuilder private func breakers(_ o: Overview) -> some View {
        let tripped = trippedBreakers(o)
        Text(verbatim: tripped.isEmpty ? w.text("再開すると、新しい実行が始まる", "New runs start once it is resumed")
            : w.text("再開すると、下の遮断も解ける。原因を直してから再開する", "Resuming also clears the breaker below. Correct the cause first"))
            .fixedSize(horizontal: false, vertical: true)
        ForEach(Array(tripped.enumerated()), id: \.offset) { _, c in
            Row(title: w.condition(c).what, details: (c.values?.failures ?? []).map { f in
                [f.at.map { w.moment($0.date) }, w.reason(f.reason), f.denials.map { w.text("断られた呼び出し \(w.amount($0)) 回", "\(w.amount($0)) calls denied") }]
                    .compactMap { $0 }.joined(separator: "  ")
            })
        }
    }
}

// MARK: - Pieces

struct PageHeader: View {
    let center: ActionCenter
    let title: String
    let w: Wording

    var body: some View {
        HStack(spacing: 6) {
            SymbolButton(symbol: Symbols.back, help: w.text("戻る", "Back")) { _ = center.back() }
            Text(verbatim: title).font(.headline)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// The buttons, and in their place the question before what lets something
/// run. "Don't" stands where the first button was, so that a second click
/// does nothing, and takes Return.
private struct Choices: View {
    @ObservedObject var center: ActionCenter
    let w: Wording
    let actions: [Action]
    var blocks: [ApprovalBlock] = []
    var confirm: String?
    var invisible = 0
    var running = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let action = center.confirming {
                Text(verbatim: w.question(action)).fixedSize(horizontal: false, vertical: true)
                if action.isApproval, invisible > 0 {
                    Label(w.invisible(invisible), systemImage: Symbols.invisible).foregroundStyle(.orange)
                    Quiet(text: w.invisibleExplained)
                }
                HStack {
                    Button(w.doNot) { center.doNot() }.keyboardShortcut(.defaultAction).focusable(false)
                    Spacer()
                    Button(w.action(action)) { center.confirm() }.focusable(false)
                }
            } else {
                if actions.contains(where: \.isApproval) {
                    ForEach(blocks, id: \.self) { block in
                        Text(verbatim: w.block(block)).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                    }
                    if blocks.contains(.unconfirmed), let confirm {
                        PanelButton(title: copied ? w.text("コピーした", "Copied") : w.text("コマンドをコピー", "Copy command"), symbol: Symbols.copy) {
                            NSPasteboard.general.clearContents()
                            copied = NSPasteboard.general.setString(confirm, forType: .string)
                        }
                        .help(confirm)
                    }
                }
                ForEach(actions.compactMap { $0 == .pause ? nil : w.actionHint($0, running: running) }, id: \.self) { Quiet(text: $0) }
                HStack {
                    ForEach(actions, id: \.self) { action in
                        Button(w.action(action)) { center.choose(action) }
                            .focusable(false)
                            .disabled(center.sending != nil || center.settling || (action.isApproval && !blocks.isEmpty))
                    }
                    if actions.isEmpty { Quiet(text: w.text("いまできる操作は無い", "There is nothing to do now")) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What nagent answered, and about which task. Between what scrolls and what
/// stands at the bottom, so that nothing moves when it comes.
struct AnswerBar: View {
    @ObservedObject var center: ActionCenter
    let w: Wording

    var body: some View {
        if let action = center.sending {
            bar { subject(center.sendingAbout)
                Text(verbatim: w.actionName(action) + w.text("：", ": ") + (center.slow ? w.waitingForAnswer : w.sending)) }
        } else if let a = center.answer {
            let words = w.answer(a.action, a.answer)
            bar {
                subject(a.about)
                Label(words.what, systemImage: a.answer.needsAttention ? Symbols.problem : "checkmark.circle")
                    .foregroundStyle(a.answer.needsAttention ? Color.orange : Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let next = words.next { Quiet(text: next) }
                switch a.answer {
                case .accepted(let said?), .refused(let said), .maybePartly(let said): Quiet(text: said.oneLine)
                default: EmptyView()
                }
            }
        }
    }

    /// The page may show another task by now.
    @ViewBuilder private func subject(_ about: ActionCenter.About?) -> some View {
        if let about {
            Button { center.open(about.id.text) } label: { Text(verbatim: about.name).font(.caption).underline().lineLimit(2) }
                .buttonStyle(.plain)
                .focusable(false)
        }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Divider()
            VStack(alignment: .leading, spacing: 4, content: content)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct Quiet: View {
    let text: String

    var body: some View {
        Text(verbatim: text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

private struct Message: View {
    let text: String

    var body: some View {
        Text(verbatim: text).foregroundStyle(.secondary).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct Facts: View {
    let rows: [(String, String?)]

    var body: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                if let value = row.1, !value.isEmpty {
                    GridRow {
                        Text(verbatim: row.0).foregroundStyle(.secondary)
                        Text(verbatim: value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .font(.callout)
    }
}

/// A text from outside: what it is, where it comes from, whether it holds
/// what cannot be seen, and all of it.
private struct Foreign: View {
    let title: String
    let text: ForeignText?
    let w: Wording
    var missing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                SectionTitle(title: title)
                if let text { Text(verbatim: w.source(text.from)).font(.caption).foregroundStyle(.tertiary) }
            }
            if let text { Lines(text: text, w: w) } else { Quiet(text: missing ?? w.text("読めなかった", "Could not be read")) }
        }
    }
}

private struct Lines: View {
    let text: ForeignText
    let w: Wording

    var body: some View {
        let invisible = text.invisibleCount
        if invisible > 0 { Label(w.invisible(invisible), systemImage: Symbols.invisible).font(.caption).foregroundStyle(.orange) }
        LazyVStack(alignment: .leading, spacing: 1) {
            ForEach(Array(text.lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line.isEmpty ? " " : line).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
