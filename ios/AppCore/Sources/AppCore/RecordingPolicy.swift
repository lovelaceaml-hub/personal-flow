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

        var notice: String? {
            switch self {
            case .asked: nil
            case .interrupted: "Another app or a call took the microphone. Everything before that was saved."
            case .audioReset: "iPhone audio restarted. Everything before that was saved."
            case .inputLost: "The microphone stopped. Everything before that was saved."
            case .limit: "Quick Notes stop at 20 minutes. This one was saved."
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

    enum Cancelled: Equatable, Sendable {
        case dropped, kept
        /// Kept as a file that could not be added to History.
        case unsaved
    }

    /// Cancel sits beside Done, so it follows the same rule as Esc on the Mac: a longer recording waits
    /// in History with Retry, and nothing sends it unasked.
    static func cancel(_ audio: CapturedAudio?, requestID: String, coordinator: DictationCoordinator, styleID: String? = nil) -> Cancelled {
        guard let audio else { return .dropped }
        do {
            if audio.seconds >= DictationCoordinator.keepOnCancel,
               try coordinator.cancelKeepingRecording(requestID: requestID, audioURL: audio.url, source: .iPhoneNote, styleID: styleID) {
                return .kept
            }
        } catch {
            return .unsaved
        }
        try? FileManager.default.removeItem(at: audio.url)
        return .dropped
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
