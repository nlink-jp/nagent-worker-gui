import Foundation

/// The languages the app speaks; macOS's settings choose (detailed design §11).
public enum Language: Sendable, CaseIterable {
    case ja, en

    public init(preferred: [String]) {
        self = preferred.first?.lowercased().hasPrefix("ja") == true ? .ja : .en
    }
}

/// What happened, and what to do next.
public struct Advice: Equatable, Sendable {
    public let what: String
    public let next: String?

    public init(_ what: String, _ next: String? = nil) {
        self.what = what
        self.next = next
    }
}

/// Every word the app shows is made here. Words of nagent that are not known
/// are shown as they are.
public struct Wording: Sendable {
    public let language: Language
    private let calendar: Calendar

    public init(_ language: Language, calendar: Calendar) {
        self.language = language
        self.calendar = calendar
    }

    public func text(_ ja: String, _ en: String) -> String { language == .ja ? ja : en }

    // MARK: - State

    public func state(_ s: AppState) -> String {
        switch s {
        case .unreadable: return text("状態を読めない", "Cannot read the state")
        case .problem: return text("異常あり", "Problem")
        case .partlyUnreadable: return text("一部を読めない", "Partly unreadable")
        case .stopped: return text("止めてある", "Stopped on purpose")
        case .running: return text("実行中", "Running")
        case .normal: return text("正常", "Normal")
        }
    }

    /// What a screen reader says of the menu bar.
    public func accessibility(_ a: Assessment) -> String {
        let count: String
        switch a.waitingCount {
        case nil: count = text("判断待ちの件数は不明", "number of decisions waiting not known")
        case 0?: count = text("判断待ちなし", "nothing waiting for you")
        case let n?: count = text("判断待ち \(n) 件", "\(n) waiting for you")
        }
        return text("nagent worker：\(state(a.state))、\(count)", "nagent worker: \(state(a.state)), \(count)")
    }

    public func stopped(_ s: StoppedReason) -> String {
        switch s {
        case .paused: return text("一時停止している", "Paused")
        case .stopping: return text("止めている途中", "Stopping")
        case .stopped: return text("停止している", "Stopped")
        case .notRegistered:
            return text("worker を登録していない。使うなら、端末で nagent worker install を実行する",
                        "The worker is not registered. To use it, run nagent worker install in a terminal")
        }
    }

    public func partial(_ r: PartialReason) -> String {
        switch r {
        case .starting: return text("worker が起動中", "The worker is starting")
        case .workerOutdated:
            return text("動いている worker が古い版で、状況を答えない。起動し直しが要る",
                        "The running worker is of an older version and does not tell its conditions. It needs a restart")
        case .processUnknown: return text("worker の状態が分からない", "The worker's state is not known")
        case .notRespondingYet: return text("手で動かした worker の答えを待っている", "Waiting for the worker started by hand to answer")
        case .conditionsTruncated: return text("状況が多すぎて、一部だけが届いている", "There are too many conditions; only some were given")
        case .ledgerNotRead(let f): return joined(text("台帳を読めていない", "The ledger has not been read"), f)
        case .entriesUnreadable(let n): return text("台帳に、読めない項目が \(n) 件ある", "\(n) ledger entries cannot be read")
        case .failuresNotListed: return text("失敗の一覧をすべては読めていない", "Not all failures have been read")
        case .waitingNotKnown: return text("承認を待つタスクの数が分からない", "How many tasks wait for approval is not known")
        case .readingEarlierRecords(let n): return text("過去の記録を読んでいる（残り \(n) 日）", "Reading earlier records (\(n) days left)")
        case .eventsNotRead(let f): return joined(text("過去の記録を読めていない", "Earlier records have not been read"), f)
        case .dayTooLong: return text("出来事が多すぎて、読み切れない日がある", "A day has too many events to read them all")
        }
    }

    private func joined(_ what: String, _ failure: NagentFailure?) -> String {
        guard let failure else { return what }
        return text("\(what)：\(failureLine(failure))", "\(what): \(failureLine(failure))")
    }

    /// In one line, with what nagent said.
    public func failureLine(_ f: NagentFailure) -> String {
        let words = failure(f)
        switch f {
        case .failed, .unreadable: return [words.what, words.next].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: text("：", ": "))
        default: return words.what
        }
    }

    public var permissionHint: String {
        text("macOS の許可の窓が出ていないか確かめる", "Look for a macOS permission dialog")
    }

    public func failure(_ f: NagentFailure) -> Advice {
        switch f {
        case .notFound:
            return Advice(text("nagent が見つからない", "nagent was not found"),
                          text("更新の途中なら自然に戻る。続くなら、設定で場所を選ぶ",
                               "If it is being upgraded this passes by itself. If it stays, choose its place in the settings"))
        case .tooOld(let v):
            return Advice(text("nagent の更新が要る（要る版 \(NagentVersion.required) 以上、今 \(v)）",
                               "nagent needs an update (\(NagentVersion.required) or later; this is \(v))"))
        case .tooNew: return Advice(text("このアプリの更新が要る", "This app needs an update"),
                                    text("nagent の答えの形が、このアプリより新しい", "nagent's answers are newer than this app"))
        case .timedOut: return Advice(text("nagent が答えない", "nagent does not answer"))
        case .tooLarge: return Advice(text("nagent の答えが大きすぎる", "nagent's answer is too large"))
        case .unreadable(let what): return Advice(text("nagent の答えを読めない", "nagent's answer cannot be read"), what)
        case .failed(_, let message):
            return Advice(text("nagent が誤りを返した", "nagent returned an error"), message.oneLine)
        case .launchFailed: return Advice(text("nagent を起動できない", "nagent cannot be started"))
        }
    }

    // MARK: - Items

    public func item(_ i: Item) -> Advice {
        switch i.kind {
        case .workerNotResponding:
            return Advice(text("worker が応答しない", "The worker does not respond"),
                          text("続くなら、端末で nagent worker stop を実行して終わらせ、再開する",
                               "If it stays, end it with nagent worker stop in a terminal, then resume"))
        case .workerNotRunning:
            return Advice(text("動くはずの worker が動いていない", "The worker should run but does not"),
                          text("端末で nagent worker status を見て、nagent worker resume で起こす",
                               "See nagent worker status in a terminal, and start it with nagent worker resume"))
        case .condition(let c): return condition(c)
        case .runbookSetOnDisk:
            return Advice(text("ディスクの手順書セットが読めない", "The runbook set on disk does not load"),
                          text("手順書を直し、端末で nagent worker runbooks を実行して確かめる",
                               "Correct the runbooks, and check them with nagent worker runbooks in a terminal"))
        case .failure(let e):
            return Advice(text("タスクが失敗した：\(reason(e.lastReason))", "A task failed: \(reason(e.lastReason))"),
                          text("理由を見て、やり直すか確認済みにする", "See why, then retry it or acknowledge it"))
        case .missed(let e): return missed(e)
        case .task(let e):
            if e.returned == true {
                return Advice(text("タスクが差し戻された", "A task was sent back"), why(e.why))
            }
            return Advice(text("タスクが承認を待っている", "A task waits for approval"), why(e.why))
        }
    }

    /// A row that stands for several.
    public func group(_ g: ItemGroup) -> Advice {
        guard g.items.count > 1, let first = g.items.first else { return g.items.first.map(item) ?? Advice("") }
        let n = g.items.count
        switch first.kind {
        case .failure(let e):
            return Advice(text("\(e.runbook ?? "?")：失敗が \(n) 件", "\(e.runbook ?? "?"): \(n) failures"))
        case .missed(let e):
            let one = missed(e)
            return Advice(text("\(one.what)（記録 \(n) 件）", "\(one.what) (\(n) records)"), one.next)
        default: return item(first)
        }
    }

    private func missed(_ e: Event) -> Advice {
        let name = e.schedule ?? "?"
        let times = e.count.map { $0 > 1 ? text("（\($0) 回）", " (\($0) times)") : "" } ?? ""
        return Advice(text("\(name)：予定を逃した\(times)", "\(name): a schedule was missed\(times)"),
                      missedReason(e.reason))
    }

    /// Why an entry waits for the operator.
    public func why(_ code: String?) -> String? {
        switch code {
        case nil: return nil
        case "passed": return text("評価器の審査は通っている", "The evaluators passed it")
        case "returned": return text("待ちか実行から審査に戻った", "It came back to review from the queue or a run")
        case "runbook_gone": return text("手順書がセットに無い", "Its runbook is not in the set")
        case "runbook_disabled": return text("手順書が使わない設定になっている", "Its runbook is disabled")
        case "runbook_unconfirmed": return text("手順書の確かめが先に要る", "Its runbook has to be confirmed first")
        case "before_evaluation": return text("評価を始める前に入った項目", "It came in before evaluation was in use")
        case "discovery_gone": return text("見つけた手順書がセットに無い", "The runbook that found it is not in the set")
        case "not_fed": return text("見つけた手順書が、この手順書へ送る設定になっていない", "The runbook that found it does not feed this one")
        case "model_set_held": return text("モデルの組のために手順書を保留にしている", "Its runbook is held for its model set")
        case let code?: return code
        }
    }

    // MARK: - Conditions

    public func condition(_ c: Condition) -> Advice {
        guard let make = Self.conditions[c.code] else {
            return Advice(text("nagent が知らせた状態：\(c.code)", "A condition nagent reported: \(c.code)"))
        }
        return make(self, c)
    }

    public static var knownConditions: Set<String> { Set(conditions.keys) }

    private func number(_ n: Int?) -> String {
        guard let n else { return "?" }
        var digits = String(abs(n)), out = ""
        while digits.count > 3 {
            out = "," + digits.suffix(3) + out
            digits = String(digits.dropLast(3))
        }
        return (n < 0 ? "-" : "") + digits + out
    }

    public func amount(_ n: Int?) -> String { number(n) }

    private func limitName(_ name: String?) -> String {
        switch name {
        case "tokens": return text("トークン", "tokens")
        case "runs": return text("実行", "runs")
        case "evaluations": return text("評価", "evaluations")
        default: return name ?? "?"
        }
    }

    private typealias Make = @Sendable (Wording, Condition) -> Advice
    private static let conditions: [String: Make] = [
        "breaker_tripped": { w, c in
            Advice(w.text("続いた失敗で遮断し、止まっている（\(c.subject?.name ?? "?")）",
                          "Stopped by the breaker after failures in a row (\(c.subject?.name ?? "?"))"),
                   w.text("失敗の理由を確かめてから再開する。再開すると遮断も解ける",
                          "See why they failed, then resume. Resuming also clears the breaker"))
        },
        "breaker_unreadable": { w, _ in
            Advice(w.text("遮断の記録が読めない", "The breaker's record cannot be read"),
                   w.text("再開すると、記録を新しく始める", "Resuming begins the record anew"))
        },
        "failures_in_a_row": { w, c in
            Advice(w.text("\(c.subject?.name ?? "?")：失敗が続いている（\(w.number(c.values?.count))/\(w.number(c.values?.limit))）",
                          "\(c.subject?.name ?? "?"): failures in a row (\(w.number(c.values?.count))/\(w.number(c.values?.limit)))"))
        },
        "runbook_unconfirmed": { w, c in
            let blocks = c.values?.blocks == "approvals"
                ? w.text("この手順書のタスクは承認できない", "Its tasks cannot be approved")
                : w.text("この手順書の実行を保留にしている", "Its runs are held")
            return Advice(w.text("\(c.subject?.name ?? "?")：手順書の確かめを待っている", "\(c.subject?.name ?? "?"): the runbook waits to be confirmed"),
                          w.text("\(blocks)。端末で全文を読んで確かめる", "\(blocks). Read it in full and confirm it in a terminal"))
        },
        "confirmations_unreadable": { w, _ in
            Advice(w.text("手順書の確かめの記録が読めない", "The record of confirmed runbooks cannot be read"),
                   w.text("端末で手順書を確かめ直す", "Confirm the runbooks again in a terminal"))
        },
        "runbook_held": { w, c in
            Advice(w.text("\(c.subject?.name ?? "?")：手順書を保留にしている", "\(c.subject?.name ?? "?"): the runbook is held"),
                   c.values?.why == "mcp"
                       ? w.text("MCP サーバーの定義を確かめ、端末で nagent worker reload を実行する",
                                "Check the MCP server's definition, then run nagent worker reload in a terminal")
                       : w.text("モデルの組の設定を確かめ、端末で nagent worker reload を実行する",
                                "Check the model set's settings, then run nagent worker reload in a terminal"))
        },
        "runbook_never_starts": { w, c in
            Advice(w.text("\(c.subject?.name ?? "?")：1 回分の上限が 1 日の上限より大きく、決して始まらない（\(w.number(c.values?.tokensPerRun)) > \(w.number(c.values?.dailyTokens))）",
                          "\(c.subject?.name ?? "?"): can never start; one run's limit is above the day's (\(w.number(c.values?.tokensPerRun)) > \(w.number(c.values?.dailyTokens)))"),
                   w.text("手順書の tokens_per_run を下げるか、1 日の上限を上げる", "Lower the runbook's tokens_per_run, or raise the day's limit"))
        },
        "limit_reached": { w, c in
            Advice(w.text("今日の\(w.limitName(c.subject?.name))の上限に届いた（\(w.number(c.values?.used))/\(w.number(c.values?.max))）",
                          "Today's limit of \(w.limitName(c.subject?.name)) is reached (\(w.number(c.values?.used))/\(w.number(c.values?.max)))"),
                   w.text("翌日まで待つか、手順書セットの上限を上げる", "Wait for the next day, or raise the limit in the runbook set"))
        },
        "count_unreadable": { w, c in
            Advice(w.text("今日の\(w.limitName(c.subject?.name))の数が読めず、上限に届いたものとして扱っている",
                          "Today's count of \(w.limitName(c.subject?.name)) cannot be read and is treated as reached"),
                   w.text("翌日まで待つ。続くなら、端末で nagent worker status を見る", "Wait for the next day. If it stays, see nagent worker status in a terminal"))
        },
        "tasks_wait_for_next_day": { w, c in
            Advice(w.text("今日の残りが足りず、\(w.number(c.values?.count)) 件が翌日を待っている",
                          "\(w.number(c.values?.count)) tasks wait for the next day: too little is left today"))
        },
        "runs_without_usage": { w, c in
            Advice(w.text("使用の記録を残さなかった実行が \(w.number(c.values?.count)) 件ある",
                          "\(w.number(c.values?.count)) runs left no record of their usage"))
        },
        "no_runbook_set": { w, _ in Advice(w.text("手順書セットがまだ無い", "There is no runbook set yet")) },
        "no_runbooks": { w, _ in Advice(w.text("セットに手順書が 1 本も無い", "The set has no runbook")) },
        "set_not_in_use": { w, _ in
            Advice(w.text("手順書セットが読めず、何も起こせない", "The runbook set does not load, so nothing starts"),
                   w.text("手順書を直し、端末で nagent worker reload を実行する", "Correct the runbooks, then run nagent worker reload in a terminal"))
        },
        "reload_failed": { w, _ in
            Advice(w.text("手順書の読み直しに失敗し、前のセットで動いている", "Reloading the runbooks failed; the worker goes on with the set it had"),
                   w.text("手順書を直し、端末で nagent worker reload を実行する", "Correct the runbooks, then run nagent worker reload in a terminal"))
        },
        "schedule_not_kept": { w, c in
            Advice(w.text("\(c.subject?.name ?? "?")：予定が正しくなく、守れない", "\(c.subject?.name ?? "?"): the schedule is not valid and cannot be kept"),
                   w.text("手順書の予定を直す", "Correct the runbook's schedule"))
        },
        "schedule_state_restarted": { w, _ in
            Advice(w.text("予定の記録が読めず、新しく始めた", "The schedules' record could not be read and was begun anew"))
        },
        "schedule_state_not_saved": { w, _ in
            Advice(w.text("予定の記録を書けない", "The schedules' record cannot be written"),
                   w.text("ディスクの空きと権限を確かめる", "Check the disk's free space and permissions"))
        },
        "clock_behind": { w, c in
            Advice(w.text("時計が戻り、追いつくまで待っている（\(w.number(c.values?.seconds)) 秒）",
                          "The clock went back; the worker waits until it catches up (\(w.number(c.values?.seconds)) s)"),
                   w.text("Mac の時刻を確かめる", "Check the Mac's time"))
        },
        "desired_unreadable": { w, _ in
            Advice(w.text("望む状態の記録が読めず、一時停止として動いている", "The desired state cannot be read; the worker behaves as paused"),
                   w.text("再開するか、一時停止し直す", "Resume, or pause again"))
        },
        "binary_missing": { w, _ in
            Advice(w.text("nagent の実行ファイルが元の場所に無い", "nagent's executable is not where it was"),
                   w.text("更新の途中なら自然に戻る。続くなら nagent を入れ直す", "If it is being upgraded this passes by itself. If it stays, install nagent again"))
        },
        "restart_pending": { w, _ in
            Advice(w.text("いまの実行が終わったら、新しい版か設定で起こし直す", "The worker restarts on a new version or configuration once the present run ends"))
        },
        "restart_needed": { w, _ in
            Advice(w.text("手で動かした worker の起こし直しが要る", "The worker started by hand has to be restarted by hand"),
                   w.text("端末で worker を終わらせて、起こし直す", "End it in the terminal, then start it again"))
        },
        "configuration_not_loaded": { w, _ in
            Advice(w.text("nagent の設定が読めない", "nagent's configuration does not load"),
                   w.text("設定ファイルを直す", "Correct the configuration file"))
        },
        "telemetry": { w, _ in Advice(w.text("テレメトリからの知らせがある", "Telemetry has something to say")) },
        "notifications_record_restarted": { w, _ in
            Advice(w.text("通知の記録が読めず、新しく始めた", "The notifications' record could not be read and was begun anew"))
        },
        "notifications_not_sent": { w, c in
            Advice(w.text("nagent が送れなかった通知が \(w.number(c.values?.count)) 件ある", "nagent could not send \(w.number(c.values?.count)) notifications"))
        },
        "notifications_held": { w, c in
            Advice(w.text("nagent が、まとめて送る通知を \(w.number(c.values?.count)) 件持っている", "nagent holds \(w.number(c.values?.count)) notifications to send together"))
        },
        "evaluating": { w, _ in Advice(w.text("タスクを評価している", "A task is being evaluated")) },
        "evaluations_waiting": { w, c in
            Advice(w.text("評価を待つタスクが \(w.number(c.values?.count)) 件ある", "\(w.number(c.values?.count)) tasks wait for evaluation"))
        },
        "evaluations_retrying": { w, c in
            Advice(w.text("評価のやり直しを待つタスクが \(w.number(c.values?.count)) 件ある", "\(w.number(c.values?.count)) tasks wait to be evaluated again"))
        },
        "entries_not_evaluated": { w, c in
            Advice(w.text("評価の対象にならず、承認を待つタスクが \(w.number(c.values?.count)) 件ある", "\(w.number(c.values?.count)) tasks are not evaluated and wait for you"))
        },
        "evaluation_held": { w, c in
            let next: String
            switch c.values?.why {
            case "perspectives": next = w.text("手順書セットの評価の観点を確かめる", "Check the evaluators' perspectives in the runbook set")
            case "model_set": next = w.text("評価に使うモデルの組の設定を確かめる", "Check the settings of the evaluators' model set")
            default: next = w.text("端末で nagent worker status を見る", "See nagent worker status in a terminal")
            }
            return Advice(w.text("タスクの評価が止まっている", "Evaluation is held"), next)
        },
        "evaluation_not_started": { w, _ in
            Advice(w.text("タスクの評価を始められなかった", "An evaluation could not be started"),
                   w.text("端末で nagent worker status を見る", "See nagent worker status in a terminal"))
        },
        "operator_review_off": { w, _ in
            Advice(w.text("評価器を通ったタスクは、承認なしで動く設定になっている", "Tasks the evaluators pass run without your approval"))
        },
        "inputs_undone": { w, c in
            Advice(w.text("入力つきの呼びかけのうち、果たさなかったものが \(w.number(c.values?.count)) 件ある（24 時間以内）",
                          "\(w.number(c.values?.count)) calls with inputs were not carried out (in 24 hours)"),
                   w.text("経過で理由を見て、要るなら呼びかけ直す", "See why in the history, and call again if needed"))
        },
        "ledger_unreadable": { w, _ in
            Advice(w.text("台帳が読めない", "The ledger cannot be read"),
                   w.text("端末で nagent worker ledger を実行して、誤りを見る", "Run nagent worker ledger in a terminal and see the error"))
        },
    ]

    public func note(_ n: Note) -> String {
        switch n {
        case .startedByHand: return text("worker は手で動かしている（ログインしても自動では起きない）", "The worker was started by hand (it does not start at login)")
        case .conditionsNotKnown: return text("worker が答えないので、手順書の確かめ待ちなどは分からない", "The worker does not answer, so conditions such as runbooks to confirm are not known")
        case .condition(let c): return condition(c).what
        case .runbookSetNotLoaded: return text("手順書セットを読めない（まだ無い場合も含む）", "The runbook set does not load (or there is none yet)")
        case .recordMissing(let n):
            return text("記録が無いか欠けている日が \(n) 日あり、その日に逃した予定は分からない",
                        "\(n) days have no record or gaps in it; schedules missed on them are not known")
        case .listBeingReread: return text("一覧を読み直している", "Reading the list again")
        case .tasksNotListed(let n):
            return text("手順書セットが読めないので、承認を待つタスク \(n) 件を一覧に出せない",
                        n == 1 ? "1 task waits for approval but cannot be listed: the runbook set does not load"
                            : "\(n) tasks wait for approval but cannot be listed: the runbook set does not load")
        case .setsMayDiffer: return text("worker が読み込んだ手順書と、ディスクの手順書が違う可能性がある", "The runbooks the worker loaded and those on disk may differ")
        }
    }

    // MARK: - Words of the ledger and the runs

    public static let knownReasons: [String: (ja: String, en: String)] = [
        "discovered": ("見つけた", "found"),
        "time": ("予定の時刻", "its scheduled time"),
        "approved": ("承認した", "approved"),
        "rejected": ("却下した", "rejected"),
        "intake_approved": ("評価器が承認した", "approved by the evaluators"),
        "intake_rejected": ("評価器が却下した", "rejected by the evaluators"),
        "evaluator_unavailable": ("評価器の答えが揃わず却下した", "rejected: the evaluators gave no full answer"),
        "overruled": ("評価器の却下を覆した", "the evaluators' rejection was overruled"),
        "cancelled": ("取り消した", "cancelled"),
        "retry": ("待ちに戻った", "back in the queue"),
        "runbook_missing": ("手順書が無くなった", "the runbook is gone"),
        "runbook_changed": ("承認の後に手順書が変わった", "the runbook changed after the approval"),
        "not_reviewed": ("審査を通っていなかった", "it had not been reviewed"),
        "unconfirmed": ("手順書を確かめていない", "the runbook is not confirmed"),
        "worker_restarted": ("worker が落ちて中断した", "interrupted: the worker went down"),
        "model_set_missing": ("モデルの設定が無いか読めない", "the model settings are missing or unreadable"),
        "model_set_changed": ("モデルの送り先が変わった", "the model's destination changed"),
        "mcp_changed": ("MCP サーバーの定義が変わった", "an MCP server's definition changed"),
        "reported_failed": ("失敗と報告した", "it reported a failure"),
        "no_result": ("結果を報告せずに終わった", "it ended without reporting a result"),
        "awake_cap": ("時間の上限を越えた", "it ran out of time"),
        "max_turns": ("ターンの上限に届いた", "it ran out of turns"),
        "token_cap": ("1 回のトークンの上限に届いた", "it ran out of tokens for one run"),
        "daily_tokens": ("今日のトークンの残りが尽きた", "the day's tokens ran out"),
        "unmetered": ("モデルの送り先が使った量を答えなかった", "the model's server did not tell the usage"),
        "start_failed": ("起動できなかった", "it could not be started"),
        "interrupted": ("途中で止めた", "it was interrupted"),
        "input_unreadable": ("入力を読めなかった", "its inputs could not be read"),
        "evaluator_no_answer": ("評価器の答えが無かった", "an evaluator gave no answer"),
        "decided": ("評価の途中で判断された", "it was decided during the evaluation"),
        "denied": ("断られた道具の呼び出しがあった", "tool calls were denied"),
        "unspecified": ("理由は特定できない", "unspecified"),
    ]

    public func reason(_ code: String?) -> String {
        guard let code else { return text("理由の記録なし", "no reason recorded") }
        if let known = Self.knownReasons[code] { return text(known.ja, known.en) }
        if let m = code.wholeMatch(of: /exit_(-?[0-9]{1,5})/) {
            return text("異常終了した（終了コード \(m.1)）", "it ended with an error (exit code \(m.1))")
        }
        return code
    }

    public static let knownMissedReasons: [String: (ja: String, en: String)] = [
        "asleep": ("Mac が眠っていた", "the Mac was asleep"),
        "stopped": ("worker を止めていた", "the worker was stopped on purpose"),
        "not_running": ("worker が動いていなかった", "the worker was not running"),
        "clock_changed": ("時計が進められた", "the clock was set forward"),
        "previous_running": ("前の実行がまだ続いていた", "the run before it was still going"),
        "no_such_time": ("その日に無い時刻だった（夏時間）", "the time did not exist that day (daylight saving)"),
        "unconfirmed": ("手順書を確かめていない", "the runbook is not confirmed"),
        "model_set_held": ("モデルの組か MCP のために保留していた", "the runbook was held for its model set or MCP servers"),
        "ledger_full": ("台帳が満杯だった", "the ledger was full"),
        "ledger_error": ("台帳に書けなかった", "the ledger could not be written"),
        "input_undeclared": ("呼びかけの入力が、手順書の宣言に無い", "an input of the call is no longer declared"),
        "input_missing": ("呼びかけに、要る入力が無い", "the call lacks an input now required"),
        "input_invalid": ("呼びかけの入力が、手順書の宣言に合わない", "an input of the call no longer fits its declaration"),
        "input_too_large": ("呼びかけの入力が大きすぎる", "an input of the call is too large"),
    ]

    public func missedReason(_ code: String?) -> String {
        guard let code else { return text("理由の記録なし", "no reason recorded") }
        return Self.knownMissedReasons[code].map { text($0.ja, $0.en) } ?? code
    }

    public func toolOutcome(_ code: String?) -> String {
        switch code {
        case nil: return text("実行中", "running")
        case "ok": return text("成功", "ok")
        case "error": return text("誤り", "error")
        case "denied": return text("断られた", "denied")
        case "interrupted": return text("中断", "interrupted")
        case "abandoned": return text("待つのをやめた", "abandoned")
        case "skipped": return text("飛ばした", "skipped")
        case let code?: return code
        }
    }

    public func runKind(_ code: String?) -> String {
        switch code {
        case "discovery": return text("発見", "discovery")
        case "idle": return text("アイドル", "idle")
        case "task": return text("タスク", "task")
        case "intake": return text("評価", "evaluation")
        default: return code ?? "?"
        }
    }

    public func heldReason(_ code: String?) -> String {
        switch code {
        case "min_interval": return text("前の呼びかけからの間隔を待っている", "waiting out the interval since the last call")
        default: return code ?? text("理由の記録なし", "no reason recorded")
        }
    }

    // MARK: - History

    public static let knownWorkerReasons: [String: (ja: String, en: String)] = [
        "start": ("起動した", "started"),
        "pause": ("一時停止した", "paused"),
        "resume": ("再開した", "resumed"),
        "stop": ("停止した", "stopped"),
        "upgrade": ("新しい版で起こし直した", "restarted on a new version"),
        "stopped_at_start": ("停止の指示があるので、起動せずに終わった", "ended at start: it is to stay stopped"),
        "signal": ("シグナルで終わった", "ended by a signal"),
        "desired_unreadable": ("望む状態を読めず、一時停止として動いた", "behaved as paused: the desired state could not be read"),
        "binary_missing": ("nagent の実行ファイルが見つからなかった", "nagent's executable was missing"),
        "breaker": ("遮断して止まった", "stopped by the breaker"),
        "config": ("設定が変わり、起こし直した", "restarted on a new configuration"),
    ]

    public func timelineTitle(_ row: TimelineRow) -> String {
        switch row.kind {
        case .run(let r):
            let name = r.runbook ?? "?"
            return r.kind == "task" || r.kind == nil ? name : text("\(name)（\(runKind(r.kind))）", "\(name) (\(runKind(r.kind)))")
        case .missed(let e): return missed(e).what
        case .decision(let e): return text("タスク：\(reason(e.reason))", "Task: \(reason(e.reason))")
        case .discovered(let e):
            return text("\(e.runbook ?? "?")：\(number(e.reported)) 件を見つけ、\(number(e.accepted)) 件を受け取った",
                        "\(e.runbook ?? "?"): \(number(e.reported)) found, \(number(e.accepted)) accepted")
        case .worker(let e):
            let why = e.reason.map { code in Self.knownWorkerReasons[code].map { text($0.ja, $0.en) } ?? code }
            return text("worker：\(why ?? workerWord(e.to))", "Worker: \(why ?? workerWord(e.to))")
        case .breaker(let e): return text("\(e.runbook ?? "?")：失敗が続いて遮断した", "\(e.runbook ?? "?"): stopped by the breaker")
        case .budget(let e):
            let name = limitName(e.budget == "intake" ? "evaluations" : e.budget)
            return text("今日の\(name)の上限に届いた", "Today's limit of \(name) was reached")
        case .unknown(let name): return name
        }
    }

    public func timelineDetail(_ row: TimelineRow) -> String? {
        switch row.kind {
        case .run(let r):
            var parts: [String] = []
            switch r.end {
            case .running: parts.append(text("実行中", "running"))
            case .notRecorded: parts.append(text("終わりの記録なし", "no record of its end"))
            case .ended:
                if r.outcome == "done" { parts.append(text("完了", "done")) } else {
                    let what = r.outcome == nil || r.outcome == "failed" ? text("失敗", "failed") : r.outcome!
                    parts.append(r.reason == nil ? what : text("\(what)：\(reason(r.reason))", "\(what): \(reason(r.reason))"))
                }
                if r.start == nil { parts.append(text("前日から", "from the day before")) }
            }
            if let d = r.duration { parts.append(duration(d)) }
            if let t = r.tokens { parts.append(text("\(number(t)) トークン", "\(number(t)) tokens")) }
            return parts.joined(separator: text("、", ", "))
        case .missed(let e):
            var parts = [missedReason(e.reason)]
            if let from = e.from.flatMap(Timestamp.init)?.date, let to = e.to.flatMap(Timestamp.init)?.date {
                parts.append(from == to ? moment(from) : text("\(moment(from))〜\(moment(to))", "\(moment(from)) – \(moment(to))"))
            }
            return parts.joined(separator: text("、", ", "))
        case .worker(let e):
            guard let from = e.from, let to = e.to, from != to else { return nil }
            return "\(workerWord(from)) → \(workerWord(to))"
        case .breaker(let e): return reason(e.reason)
        case .budget(let e): return e.used == nil ? nil : "\(number(e.used))/\(number(e.limit))"
        case .decision, .discovered, .unknown: return nil
        }
    }

    private func workerWord(_ code: String?) -> String {
        switch code {
        case "running": return text("動作中", "running")
        case "paused": return text("一時停止", "paused")
        case "stopped": return text("停止", "stopped")
        case "exited": return text("終了", "exited")
        default: return code ?? "?"
        }
    }

    public func day(_ r: DayRecord) -> String? {
        switch r {
        case .complete: return nil
        case .nothingHappened: return text("この日は何も起きていない", "Nothing happened on this day")
        case .noRecord: return text("この日の記録なし", "No record of this day")
        case .mayHaveGaps: return text("この日の記録には欠けがありうる", "This day's record may have gaps")
        }
    }

    // MARK: - Times

    public func duration(_ seconds: Double) -> String {
        let s = Int(max(0, seconds.isFinite ? min(seconds, 1e9) : 0))
        if s < 60 { return text("\(s) 秒", "\(s)s") }
        if s < 3600 { return text("\(s / 60) 分 \(s % 60) 秒", "\(s / 60)m \(s % 60)s") }
        if s < 86400 { return text("\(s / 3600) 時間 \(s / 60 % 60) 分", "\(s / 3600)h \(s / 60 % 60)m") }
        return text("\(s / 86400) 日 \(s / 3600 % 24) 時間", "\(s / 86400)d \(s / 3600 % 24)h")
    }

    public func clock(_ date: Date) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return pad(c.hour) + ":" + pad(c.minute)
    }

    public func date(_ date: Date) -> String {
        let c = calendar.dateComponents([.month, .day, .weekday], from: date)
        let i = (c.weekday ?? 1) - 1
        let ja = ["日", "月", "火", "水", "木", "金", "土"][i], en = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][i]
        return text("\(c.month!) 月 \(c.day!) 日（\(ja)）", "\(en) \(c.month!)/\(c.day!)")
    }

    /// A date and a time, short.
    public func moment(_ date: Date) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return "\(c.month!)/\(c.day!) \(clock(date))"
    }

    /// The time, with the date unless it is today.
    public func when(_ date: Date, now: Date) -> String {
        calendar.isDate(date, inSameDayAs: now) ? clock(date) : moment(date)
    }

    private func pad(_ n: Int?) -> String { (n ?? 0) < 10 ? "0\(n ?? 0)" : "\(n ?? 0)" }

    // MARK: - Where a text comes from

    public func source(_ from: String) -> String {
        switch from {
        case "task": return text("タスク（外から来た文章）", "Task (text from outside)")
        case "caller": return text("呼んだ側の入力", "The caller's input")
        case "evaluator": return text("評価器のモデルの出力", "The evaluator's model's output")
        case "child": return text("実行の報告", "The run's report")
        case "operator": return text("あなたの書いた理由", "Your reason")
        case "runbook": return text("手順書", "Runbook")
        case "error": return text("誤りの文", "Error message")
        case "nagent": return text("nagent の答え", "nagent's answer")
        default: return from
        }
    }
}
