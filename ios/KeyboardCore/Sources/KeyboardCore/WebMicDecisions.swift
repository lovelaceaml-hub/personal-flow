import Foundation

/// Pure decisions the keyboard's WebMic capture makes about the audio it hears. No UIKit or WebKit,
/// so they are unit tested with `swift test` on the Mac. `WebMicRecorder` (iOS only) calls them.
public enum WebMicDecisions {
    /// A mute this long means the mic was really lost: the capture is abandoned, nothing pasted.
    public static func muteInterrupts(durationMS ms: Int) -> Bool {
        ms >= 1000
    }

    /// A shorter mute (100 ms up to 1 s) may have dropped a word such as "not", so the result is
    /// shown for a manual Insert instead of being pasted automatically. It does not fail the
    /// dictation: brief system mutes on a real iPhone would otherwise fail every dictation.
    public static func muteNeedsReview(durationMS ms: Int) -> Bool {
        ms >= 100
    }

    /// Mean-square RMS (0...1) at or above this counts a 100 ms chunk as speech. Room noise that
    /// auto gain control lifts sits below it; normal speech sits well above.
    public static let voicedRMSThreshold = 0.01

    public static func isVoicedRMS(_ rms: Double) -> Bool {
        rms >= voicedRMSThreshold
    }
}
