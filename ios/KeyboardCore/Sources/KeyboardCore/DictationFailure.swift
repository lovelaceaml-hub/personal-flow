import Foundation
import PersonalFlowContracts

/// Why a dictation produced no text, and whether its audio can be sent again.
struct DictationFailure: Equatable, Sendable {
    enum Cause { case microphone, connection, service }

    let cause: Cause
    let message: String
    /// The saved recording to send again. Nil when there is nothing to retry.
    var retryID: String?
    /// The keyboard cannot record here, but the app can. The message comes with a link to it.
    var offersApp = false

    init(_ cause: Cause, _ message: String, retryID: String? = nil) {
        self.cause = cause
        self.message = message
        self.retryID = retryID
    }

    init(_ error: any Error, retryID: String?) {
        let offline = (error as? CloudError)?.code == "network_unreachable"
        self.init(offline ? .connection : .service,
                  error is CancellationError ? "Transcription was interrupted" : error.localizedDescription,
                  retryID: retryID)
    }

    static let noSoundHere: Self = {
        var failure = Self(.microphone, "No sound from the mic in this app. Personal Flow can listen instead.")
        failure.offersApp = true
        return failure
    }()

    var symbol: String {
        switch cause {
        case .microphone: "mic.slash.fill"
        case .connection: "wifi.slash"
        case .service: "exclamationmark.triangle.fill"
        }
    }
}

/// What the bar above the keys shows. Several things can be true at once. A failed dictation
/// comes first: until it is seen, he believes his words are on their way.
enum TopBar: Equatable {
    case failed, editing, editMessage, selection, editUndo, replacementUndo, correction
    case swipeMissed, swipeChoices, finishedMessage, emoji, blockedTyping, blocked
    case dictationUndo, processing, suggestions

    struct Conditions {
        /// The keys are in use: not recording, processing or reviewing a dictation.
        var typing = true
        var failed = false
        var processing = false
        var blocked = false
        var editing = false
        var editMessage = false
        var selection = false
        var editUndo = false
        var replacementUndo = false
        var correction = false
        var swipeMissed = false
        var swipeChoices = false
        var finishedMessage = false
        var emoji = false
        var typingMessage = false
        var dictationUndo = false
    }

    static func showing(_ now: Conditions) -> TopBar {
        if now.failed { return .failed }
        if now.typing {
            if now.editing { return .editing }
            if now.editMessage { return .editMessage }
            if now.selection { return .selection }
            if now.editUndo { return .editUndo }
            if now.replacementUndo { return .replacementUndo }
            if now.correction && !now.swipeChoices { return .correction }
            if now.swipeMissed { return .swipeMissed }
            if now.swipeChoices { return .swipeChoices }
            if now.finishedMessage && !now.dictationUndo { return .finishedMessage }
            if now.emoji { return .emoji }
            if now.blocked && now.typingMessage { return .blockedTyping }
        }
        if now.blocked { return .blocked }
        if now.dictationUndo { return .dictationUndo }
        return now.processing ? .processing : .suggestions
    }
}
