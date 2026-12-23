import AppKit
import NagentWorkerCore
@preconcurrency import UserNotifications

/// Shows notices through macOS (detailed design §8).
@MainActor
final class Notices: NSObject, UNUserNotificationCenterDelegate {
    private let wording: Wording
    private let open: @MainActor () -> Void

    init(wording: Wording, open: @escaping @MainActor () -> Void) {
        self.wording = wording
        self.open = open
        super.init()
    }

    /// `answered`: macOS knows whether notices may be shown. One made before
    /// that would be lost.
    func start(answered: @escaping @MainActor @Sendable () -> Void) {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        // macOS asks the user the first time only.
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in Task { @MainActor in answered() } }
    }

    /// One identifier for each kind: a new one takes the place of the last.
    func show(_ notice: Notice) {
        let words = wording.notice(notice)
        let content = UNMutableNotificationContent()
        content.title = words.what
        content.body = words.next ?? ""
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: notice.kind.rawValue, content: content, trigger: nil))
    }

    static func isDenied() async -> Bool {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { open() }
    }
}
