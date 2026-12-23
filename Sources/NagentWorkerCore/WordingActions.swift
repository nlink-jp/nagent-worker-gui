/// The words of actions and notifications (detailed design §6, §8).
extension Wording {
    /// A button.
    public func action(_ a: Action) -> String {
        switch a {
        case .approve: return text("承認する", "Approve")
        case .overrule: return text("却下を覆して承認する", "Overrule and approve")
        case .reject: return text("却下する", "Reject")
        case .cancel: return text("取り消す", "Cancel task")
        case .retry: return text("再試行する", "Retry")
        case .pause: return text("一時停止する", "Pause")
        case .resume: return text("再開する", "Resume")
        }
    }

    /// The same, as a thing that was done.
    public func actionName(_ a: Action) -> String {
        switch a {
        case .approve: return text("承認", "Approval")
        case .overrule: return text("覆しの承認", "Overruling")
        case .reject: return text("却下", "Rejection")
        case .cancel: return text("取り消し", "Cancelling")
        case .retry: return text("再試行", "Retry")
        case .pause: return text("一時停止", "Pause")
        case .resume: return text("再開", "Resume")
        }
    }

    public func question(_ a: Action) -> String {
        switch a {
        case .overrule:
            return text("評価器の却下を覆して、このタスクを実行させますか？", "Overrule the evaluators and let this task run?")
        case .resume: return text("worker を再開しますか？", "Resume the worker?")
        default: return text("このタスクを、見せた手順書で実行させますか？", "Let this task run with the runbook shown?")
        }
    }

    public var doNot: String { text("しない", "Don't") }

    public func actionHint(_ a: Action, running: Bool) -> String? {
        switch a {
        case .cancel where running: return text("実行中。取り消すと、worker が実行を止める", "It is running. Cancelling makes the worker stop the run")
        case .pause: return text("動いている実行は終わりまで続く。新しい実行は始まらない", "A run that is going on finishes. No new one starts")
        default: return nil
        }
    }

    public func answer(_ a: Action, _ answer: ActionAnswer) -> Advice {
        let name = actionName(a)
        switch answer {
        case .accepted: return Advice(text("\(name)：nagent が受け付けた", "\(name): nagent accepted it"))
        case .runbookChanged:
            return Advice(text("見た後に手順書が変わったので、承認していない", "The runbook changed after you saw it, so the task was not approved"),
                          text("いまの手順書を読んでから、決め直す", "Read the runbook as it is now and decide again"))
        case .refused: return Advice(text("\(name)：nagent が断った", "\(name): nagent refused"))
        case .maybePartly:
            return Advice(text("\(name)：nagent が誤りを返した。一部は効いている可能性がある", "\(name): nagent reported an error. It may have worked in part"),
                          text("いまの状態を確かめる", "Check the state as it is now"))
        case .unknown:
            return Advice(text("\(name)：通ったか分からない", "\(name): it is not known whether it went through"),
                          text("いまの状態を確かめてから、要るならやり直す。自動では送り直さない", "Check the state as it is now, and do it again if needed. It is not sent again by itself"))
        case .notSent: return Advice(text("\(name)：nagent を起動できず、送っていない", "\(name): nagent could not be started, and nothing was sent"))
        case .changedSinceSeen:
            return Advice(text("\(name)：見た後に変わったので、送っていない", "\(name): it changed after you saw it, and nothing was sent"),
                          text("新しい内容を読んでから、決め直す", "Read what it is now and decide again"))
        case .notReread(let failure):
            return Advice(text("\(name)：送る前に確かめられず、送っていない（\(self.failure(failure).what)）",
                               "\(name): it could not be checked before sending, and nothing was sent (\(self.failure(failure).what))"))
        }
    }

    public var waitingForAnswer: String { text("nagent の答えを待っている", "Waiting for nagent's answer") }
    public var sending: String { text("送っている", "Sending") }

    public func block(_ b: ApprovalBlock) -> String {
        switch b {
        case .runbookSet: return text("手順書セットが読めないので、承認できない", "It cannot be approved: the runbook set does not load")
        case .runbookGone: return text("手順書がセットに無いので、承認できない", "It cannot be approved: its runbook is not in the set")
        case .unconfirmed: return text("手順書の確かめが先に要る。端末で確かめる", "Its runbook has to be confirmed first, in a terminal")
        case .disabled: return text("手順書が使わない設定になっている", "Its runbook is disabled")
        case .unseen(let fields):
            let names = fields.map { ForeignText(untrusted: $0, from: "nagent").oneLine }.joined(separator: text("、", ", "))
            return text("読めなかった欄がある（\(names)）。見ないまま承認することになるので、承認できない",
                        "Some fields could not be read (\(names)). It cannot be approved without seeing them")
        case .unexpectedForm: return text("nagent の答えが想定と違うので、承認できない", "It cannot be approved: nagent's answer is not of the expected form")
        }
    }

    public func invisible(_ n: Int) -> String {
        text("見えない文字が \(n) 個ある", n == 1 ? "1 invisible character" : "\(n) invisible characters")
    }

    public var invisibleExplained: String {
        text("異体字を使う名前にもふつうにある。覚えの無い所にあれば、モデルにだけ読める文が隠れているかもしれない",
             "Names written with character variants have them, too. Where you do not expect any, they may hide a text only the model reads")
    }

    public var evaluatorWarning: String {
        text("理由は評価器のモデルの出力で、タスクの文章に左右されうる", "The reasons are the output of the evaluators' model, which the task's text can influence")
    }

    public func entryState(_ code: String) -> String {
        switch code {
        case "review": return text("審査中", "under review")
        case "queued": return text("実行待ち", "waiting to run")
        case "running": return text("実行中", "running")
        case "done": return text("完了", "done")
        case "failed": return text("失敗", "failed")
        case "rejected": return text("却下", "rejected")
        case "stopped": return text("取り消し", "cancelled")
        default: return code
        }
    }

    public func verdict(_ code: String?) -> String {
        switch code {
        case "approved": return text("承認", "approved")
        case "rejected": return text("却下", "rejected")
        case "none", nil: return text("判定なし", "no verdict")
        case let code?: return code
        }
    }

    // MARK: - Notifications: set phrases and numbers only

    public func notice(_ n: Notice) -> Advice {
        switch n.kind {
        case .approvals:
            return Advice(text("承認を待つタスクがある", "Tasks wait for your approval"), text("\(n.count) 件", "\(n.count) waiting"))
        case .runbooks:
            return Advice(text("確かめを待つ手順書がある", "Runbooks wait to be confirmed"), text("\(n.count) 件", "\(n.count) waiting"))
        case .workerDown:
            return Advice(text("nagent の worker が止まっている", "nagent's worker is down"),
                          text("動いているはずなのに、1 分以上答えない", "It should be running, but has not answered for over a minute"))
        }
    }
}
