import AppKit
import NagentWorkerCore
import SwiftUI

/// A page of the panel (detailed design §7.6).
struct SettingsView: View {
    @ObservedObject var monitor: Monitor
    @ObservedObject var center: ActionCenter
    @State private var atLogin = LoginItem.isEnabled
    @State private var loginError: String?
    @State private var denied = false
    @State private var inUse: String?
    @State private var placeError: String?

    var body: some View {
        let w = monitor.wording
        VStack(spacing: 0) {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 6) {
                SymbolButton(symbol: Symbols.back, help: w.text("戻る", "Back")) { _ = center.back() }
                Text(verbatim: w.text("設定", "Settings")).font(.headline)
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: Binding(get: { atLogin }, set: setAtLogin)) { Text(verbatim: w.text("ログイン時に起動する", "Launch at login")) }
                    .focusable(false)
                if let loginError { Text(verbatim: loginError).font(.caption).foregroundStyle(.orange) }
            }
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: Binding(get: { monitor.notificationsEnabled }, set: monitor.setNotifications)) {
                    Text(verbatim: w.text("通知を出す", "Show notifications"))
                }
                .focusable(false)
                Quiet(text: w.text("承認待ち、手順書の確かめ待ち、worker の停止だけを知らせる。ほかは nagent が知らせる",
                                   "Only for tasks to approve, runbooks to confirm and a worker that is down. nagent notifies of the rest"))
                if denied {
                    Text(verbatim: w.text("macOS で許可されていない。システム設定の「通知」で NagentWorker を許可する",
                                          "macOS does not allow it. Allow NagentWorker in System Settings, Notifications"))
                        .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                SectionTitle(title: w.text("nagent の場所", "Where nagent is"))
                Text(verbatim: inUse ?? w.text("確かめている", "Checking")).font(.callout).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    PanelButton(title: w.text("選ぶ…", "Choose…"), action: choose)
                    PanelButton(title: w.text("既定に戻す", "Back to default")) {
                        placeError = nil
                        monitor.useDefaultPlace()
                    }
                    .disabled(monitor.chosenPlace == nil)
                }
                if let placeError { Text(verbatim: placeError).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
            AnswerBar(center: center, w: w)
        }
        .task(id: monitor.chosenPlace) { await look() }
        .task { denied = await Notices.isDenied() }
    }

    private func look() async {
        let w = monitor.wording
        if let found = await monitor.nagentInUse() {
            let place = ForeignText(untrusted: found.place, from: "place").oneLine
            inUse = "\(place)\n\(found.version.map(\.description) ?? w.text("版が分からない", "version not known"))"
        } else {
            inUse = monitor.chosenPlace.map { w.text("見つからない：", "Not found: ") + ForeignText(untrusted: $0, from: "place").oneLine }
                ?? w.text("見つからない", "Not found")
        }
    }

    private func setAtLogin(_ on: Bool) {
        do {
            try LoginItem.set(on)
            loginError = nil
        } catch {
            loginError = monitor.wording.text("登録を変えられなかった：", "The registration could not be changed: ") + error.localizedDescription
        }
        atLogin = LoginItem.isEnabled
        if on, !atLogin, loginError == nil {
            loginError = monitor.wording.text("システム設定の「ログイン項目」で許可が要る", "It has to be allowed in System Settings, Login Items")
        }
    }

    private func choose() {
        let w = monitor.wording
        let open = NSOpenPanel()
        open.canChooseFiles = true
        open.canChooseDirectories = false
        open.allowsMultipleSelection = false
        // The link is kept: what a Homebrew upgrade changes is where it points.
        open.resolvesAliases = false
        open.showsHiddenFiles = true
        open.message = w.text("nagent の実行ファイルを選ぶ", "Choose nagent's executable")
        center.choosing = true
        open.begin { response in
            MainActor.assumeIsolated {
                center.choosing = false
                guard response == .OK, let url = open.url else { return }
                Task {
                    if let failure = await monitor.choose(place: url.path) {
                        placeError = w.text("使えない：", "It cannot be used: ") + w.failureLine(failure)
                    } else {
                        placeError = nil
                    }
                }
            }
        }
    }
}
