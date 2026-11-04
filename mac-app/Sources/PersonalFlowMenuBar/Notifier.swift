import AppKit
import PersonalFlowCore
import UserNotifications

/// User-visible messages. Two surfaces, on purpose: a banner for the moment it happens, and
/// a line in the menu that stays there — a banner Anthony missed is the same as no message.
@MainActor
final class Notifier {

    /// The last thing worth saying, shown in the menu until it is replaced.
    private(set) var lastMessage: String?

    /// `UNUserNotificationCenter` requires a real bundle; from `swift run` there isn't one,
    /// and touching it would crash. The menu line still works either way.
    private var canUseSystemNotifications: Bool { Bundle.main.bundleIdentifier != nil }

    func requestAuthorization() {
        guard canUseSystemNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    func show(_ message: String, title: String = "Personal Flow") {
        lastMessage = message
        guard canUseSystemNotifications else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        // Message text is written by us or by the daemon's error taxonomy — never the
        // transcript, which must not leave the paste path.
        content.body = message
        let request = UNNotificationRequest(
            identifier: UUID().uuidString, content: content, trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    /// The one case System Settings cannot fix on its own: macOS has a stale "denied" for
    /// this app but does not list it, so there is no switch to turn on. Clearing the record
    /// makes macOS ask again from scratch.
    func microphoneNeedsReset() {
        show(
            "If Personal Flow isn't listed under Microphone, open Terminal and run: "
            + "tccutil reset Microphone \(Bundle.main.bundleIdentifier ?? ClientProfile.productionBundleID) — then reopen Personal Flow.",
            title: "Microphone permission"
        )
    }

    func clear() {
        lastMessage = nil
    }
}
