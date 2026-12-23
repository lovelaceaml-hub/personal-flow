import PersonalFlowCore
import UserNotifications

/// A banner for a failure he can still act on, in case he misses the pill. Everything else is said
/// once, on the pill.
@MainActor
struct Notifier {
    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    /// Never include the transcript.
    func show(_ message: String) {
        let content = UNMutableNotificationContent()
        content.title = "Personal Flow"
        content.body = message
        // One slot, so a run of failures does not pile up.
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "dictation-failure", content: content, trigger: nil)
        )
    }
}
