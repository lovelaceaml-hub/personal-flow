#if os(iOS)
import AppIntents
import Foundation

public extension Notification.Name {
    static let personalFlowStartSession = Notification.Name("app.personalflow.pff13dffad81c8.intent.startSession")
    static let personalFlowStartQuickNote = Notification.Name("app.personalflow.pff13dffad81c8.intent.startQuickNote")
}

public struct StartFlowSessionIntent: AppIntent {
    public static let title: LocalizedStringResource = "Start Flow Session"
    public static let description = IntentDescription("Warms up Personal Flow so you can dictate inline from the keyboard.")
    public static let openAppWhenRun = true

    public init() {}

    @MainActor
    public func perform() async throws -> some IntentResult {
        NotificationCenter.default.post(name: .personalFlowStartSession, object: nil)
        return .result()
    }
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
            intent: StartFlowSessionIntent(),
            phrases: [
                "Start \(.applicationName)",
                "Start Flow in \(.applicationName)"
            ],
            shortTitle: "Start Flow",
            systemImageName: "waveform"
        )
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
