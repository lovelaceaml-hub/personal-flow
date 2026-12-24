import AppIntents
import Foundation

/// Stop in the Live Activity of a continuous dictation. A `LiveActivityIntent` runs in the app, which is
/// recording, without bringing it to the front. Compiled into the app as well as the widget for that.
struct StopDictationIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Dictation"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        // The name AppCore listens for as personalFlowStopRecording.
        NotificationCenter.default.post(name: Notification.Name("com.anthony.personalflow.intent.stopRecording"), object: nil)
        return .result()
    }
}
