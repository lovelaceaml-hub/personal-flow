import AppIntents
import Foundation

/// Starts a Quick Note from Control Center or the Lock Screen. Compiled into the app as well as the
/// widget, because an intent that opens the app runs in the app.
struct StartFlowControlIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Quick Note"
    static let openAppWhenRun = true
    /// RecordQuickNoteIntent already offers this in Shortcuts.
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        // The name AppCore listens for as personalFlowStartQuickNote.
        NotificationCenter.default.post(name: Notification.Name("com.anthony.personalflow.intent.startQuickNote"), object: nil)
        return .result()
    }
}
