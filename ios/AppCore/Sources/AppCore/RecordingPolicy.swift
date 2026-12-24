import Foundation
import PersonalFlowContracts

/// What one finished capture holds.
struct CapturedAudio: Equatable, Sendable {
    var url: URL
    var seconds: Double
    /// Loudest sample, 0...1.
    var peak: Float
    /// False when any buffer could not be converted or written.
    var complete: Bool
}

/// Decides what happens to a Quick Note when something outside the app touches the microphone,
/// and what to keep when it ends. A recording is deleted only when it holds no speech, or when the
/// person cancels it within its first seconds.
enum RecordingPolicy {
    static let maxSeconds: Double = 1200 // 20 minutes
    /// A whole recording below this (about -40 dBFS) is too quiet to transcribe unasked. Silence
    /// sent to a transcriber is how invented sentences appear.
    static let quietPeak: Float = 0.01

    enum Event: Equatable, Sendable {
        /// Stop on the Live Activity.
        case stopLink
        /// A call, Siri or another app took the microphone.
        case interrupted
        case audioReset
        /// AirPods connected or removed, or another change to the input format.
        case inputChanged
    }

    enum EndReason: Equatable, Sendable {
        case asked, interrupted, audioReset, inputLost, limit
        /// The person closed the app while a continuous dictation was running.
        case appClosed

        /// What the keyboards say about a continuous dictation. Nil when a keyboard asked for the end.
        func ending(askedByKeyboard: Bool) -> ContinuousDictation.Ending? {
            switch self {
            case .asked: askedByKeyboard ? nil : .stopped
            case .interrupted, .audioReset, .inputLost: .interrupted
            case .limit: .limit
            case .appClosed: .appClosed
            }
        }

        var notice: String? {
            switch self {
            case .asked: nil
            case .interrupted: "Another app or a call took the microphone. Everything before that was saved."
            case .audioReset: "iPhone audio restarted. Everything before that was saved."
            case .inputLost: "The microphone stopped. Everything before that was saved."
            case .limit: "Quick Notes stop at 20 minutes. This one was saved."
            case .appClosed: "Personal Flow was closed. Everything before that was saved."
            }
        }
    }

    enum Response: Equatable, Sendable {
        case ignore, rebuildInput, finish(EndReason)
    }

    static func response(to event: Event, isRecording: Bool) -> Response {
        guard isRecording else { return .ignore }
        switch event {
        case .stopLink: return .finish(.asked)
        case .interrupted: return .finish(.interrupted)
        case .audioReset: return .finish(.audioReset)
        case .inputChanged: return .rebuildInput
        }
    }

    enum Outcome: Equatable, Sendable {
        case transcribe
        case keepForRetry(code: String, message: String)
        case discard
    }

    static func outcome(of audio: CapturedAudio?) -> Outcome {
        guard let audio, audio.seconds >= 0.3, audio.peak > 0 else { return .discard }
        if !audio.complete {
            return .keepForRetry(code: "audio_incomplete",
                                 message: "Part of this recording is missing. The rest is saved. Tap Retry to transcribe it.")
        }
        if audio.peak < quietPeak {
            return .keepForRetry(code: "audio_quiet",
                                 message: "This recording is very quiet. It is saved. Tap Retry to transcribe it anyway.")
        }
        return .transcribe
    }

    /// Closes a continuous dictation: the audio goes to Records first, and only then do the keyboards hear
    /// about it. Returns whether something was saved.
    @discardableResult
    static func close(_ audio: CapturedAudio?, dictation id: String, styleID: String?, reason: EndReason, askedByKeyboard: Bool,
                      coordinator: DictationCoordinator, store: ContinuousDictationStore) -> Bool {
        var ending = reason.ending(askedByKeyboard: askedByKeyboard)
        var saved = false
        let seconds = audio?.seconds ?? 0
        switch outcome(of: audio) {
        case .discard:
            if let audio { try? FileManager.default.removeItem(at: audio.url) }
            ending = .noSpeech
        case .transcribe:
            saved = (try? coordinator.keepContinuousDictation(id, styleID: styleID)) ?? false
            if !saved { ending = .notSaved }
        case .keepForRetry(let code, let message):
            // Silence sent to a transcriber is how invented sentences appear, so nobody types this one unasked.
            if audio?.complete == true { ending = .tooQuiet }
            saved = (try? coordinator.keepContinuousDictation(id, styleID: styleID, code: code, message: message)) ?? false
            if !saved { ending = .notSaved }
        }
        if store.end(id, ending, saved: saved, complete: audio?.complete ?? false, seconds: seconds) {
            coordinator.dropContinuousDictation(id, seconds: seconds, styleID: styleID)
            return false
        }
        return saved
    }

    enum Cancelled: Equatable, Sendable {
        case dropped, kept
        /// Kept as a file that could not be added to History.
        case unsaved
    }

    /// Cancel sits beside Done, so it follows the same rule as Esc on the Mac: a longer recording waits
    /// in History with Retry, and nothing sends it unasked.
    static func cancel(_ audio: CapturedAudio?, requestID: String, coordinator: DictationCoordinator,
                       source: AudioSourceKind = .iPhoneNote, styleID: String? = nil) -> Cancelled {
        guard let audio else { return .dropped }
        do {
            if audio.seconds >= DictationCoordinator.keepOnCancel,
               try coordinator.cancelKeepingRecording(requestID: requestID, audioURL: audio.url, source: source, styleID: styleID) {
                return .kept
            }
        } catch {
            return .unsaved
        }
        try? FileManager.default.removeItem(at: audio.url)
        return .dropped
    }
}

/// What the app does next while it records a continuous dictation. It looks several times a second.
struct DictationWatch {
    enum Step: Equatable {
        case goOn
        /// Renew the sign that the microphone is on. `warns` is true once, when the end is near.
        case showSign(endsSoon: Bool, warns: Bool)
        case finish(RecordingPolicy.EndReason, askedByKeyboard: Bool)
        case cancel
    }

    /// Well under the 45 seconds after which the sign says that it stopped.
    static let signInterval: TimeInterval = 20
    private var stall: CaptureStall
    private var signAt: TimeInterval
    private var warned = false

    init(now: TimeInterval) {
        stall = CaptureStall(now: now)
        signAt = now
    }

    /// `report` gives what the shared file says. It throws when the file is busy, which is over a moment later.
    mutating func step(seconds: Double, now: TimeInterval, report: () throws -> ContinuousDictation.Phase?) -> Step {
        do {
            switch try report() {
            case .finishing: return .finish(.asked, askedByKeyboard: true)
            case .cancelling: return .cancel
            // A keyboard already saved it, because this app was silent for too long.
            case nil: return .finish(.interrupted, askedByKeyboard: false)
            default: break
            }
        } catch {}
        if seconds >= ContinuousDictation.maxSeconds { return .finish(.limit, askedByKeyboard: false) }
        if stall.isStalled(captured: seconds, now: now) { return .finish(.inputLost, askedByKeyboard: false) }
        let warns = ContinuousDictation.isNearEnd(seconds, byKeyboard: false) && !warned
        guard warns || now - signAt >= Self.signInterval else { return .goOn }
        signAt = now
        warned = warned || warns
        return .showSign(endsSoon: warned, warns: warns)
    }
}

/// Notices a microphone that stopped delivering audio without saying so.
struct CaptureStall {
    static let limit: TimeInterval = 5
    private var captured = 0.0
    private var advancedAt: TimeInterval

    init(now: TimeInterval) { advancedAt = now }

    mutating func isStalled(captured next: Double, now: TimeInterval) -> Bool {
        if next > captured {
            captured = next
            advancedAt = now
        }
        return now - advancedAt >= Self.limit
    }
}
