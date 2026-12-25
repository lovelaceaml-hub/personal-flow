#if os(iOS)
import AppIntents
import Foundation

public extension Notification.Name {
    static let personalFlowStartQuickNote = Notification.Name("com.anthony.personalflow.intent.startQuickNote")
    static let personalFlowStopRecording = Notification.Name("com.anthony.personalflow.intent.stopRecording")
}

public struct RecordQuickNoteIntent: AppIntent {
    public static let title: LocalizedStringResource = "Record Quick Voice Note"
    public static let description = IntentDescription("Opens Personal Flow and starts recording a voice note immediately.")
    public static let openAppWhenRun = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .personalFlowStartQuickNote, object: nil)
        return .result()
    }
}

public struct PersonalFlowShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RecordQuickNoteIntent(),
            phrases: [
                "Record a note in \(.applicationName)",
                "Quick note with \(.applicationName)"
            ],
            shortTitle: "Quick Note",
            systemImageName: "mic.badge.plus"
        )
    }
}
#endif
