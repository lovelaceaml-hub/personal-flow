import AppIntents
import Foundation
import PersonalFlowContracts

/// Starts or stops a continuous dictation from Control Center, the Lock Screen or the Action Button, without
/// opening Personal Flow. `AudioRecordingIntent` lets the app start the microphone in the background, and
/// `LiveActivityIntent` makes iOS run this in the app and not in the widget. Compiled into both for that.
struct DictateControlIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Dictate"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    static var supportedModes: IntentModes { .background }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let press = DictateControl.press else {
            throw DictateControl.Refusal("Open Personal Flow once, then try again.")
        }
        try await press()
        return .result()
    }
}
