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

    /// Seconds of speech in a recording, from the RMS of each 100 ms chunk, judged against the
    /// room's own noise floor rather than one fixed level. On Anthony's iPhone the mic runs quiet
    /// (speech peaks near 0.05), so the old fixed 0.01 floor counted 2.5 s of a 72 s reading as
    /// speech and could throw a short, quiet sentence away as silence.
    ///
    /// Threshold = max(0.0015, 3 x noise), noise = 10th-percentile chunk RMS capped at 0.002, so a
    /// recording that is speech from the first chunk still has a threshold of at most 0.006.
    public static func speechSeconds(chunkRMS: [Double]) -> (seconds: Double, threshold: Double, noise: Double) {
        guard !chunkRMS.isEmpty else { return (0, 0, 0) }
        let sorted = chunkRMS.sorted()
        let noise = min(sorted[Int(Double(sorted.count - 1) * 0.1)], 0.002)
        let threshold = max(0.0015, noise * 3)
        let voiced = chunkRMS.filter { $0 >= threshold }.count
        return (Double(voiced) * 0.1, threshold, noise)
    }
}
