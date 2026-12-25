import PersonalFlowContracts

/// Pure decisions the keyboard's WebMic capture makes about the audio it hears. No UIKit or WebKit,
/// so they are unit tested with `swift test` on the Mac. `WebMicRecorder` (iOS only) calls them.
enum WebMicDecisions {
    /// A mute this long means the mic was really lost: the capture is abandoned, nothing pasted.
    static func muteInterrupts(durationMS ms: Int) -> Bool {
        ms >= 1000
    }

    /// A shorter mute (100 ms up to 1 s) may have dropped a word such as "not", so the result is
    /// shown for a manual Insert instead of being pasted automatically. It does not fail the
    /// dictation: brief system mutes on a real iPhone would otherwise fail every dictation.
    static func muteNeedsReview(durationMS ms: Int) -> Bool {
        ms >= 100
    }

    /// Whether a capture holds enough speech to send or keep. Never send silence on, or a
    /// transcriber may invent text. Judged by speech duration, not one loud sample.
    static func hasSpeech(seconds: Double, speechSeconds: Double) -> Bool {
        seconds >= 0.3 && speechSeconds >= 0.25
    }

    /// A microphone gives some noise in any room. Nothing but zeros for this long means iOS or another app holds it.
    static let soundWait = 3.0

    enum HiddenStep: Equatable {
        case goOn, finish, cancel
        case end(ContinuousDictation.Ending)
        /// Somebody saved it already, because this process was silent for too long.
        case letGo
    }

    /// What a recording does next while its keyboard is hidden. `phase` is what the shared file says, nil when it
    /// is about another recording. `silent` is the time without any
    /// audio, `soundless` the time with nothing but zeros. Some headsets send zeros between sentences, so that one is longer.
    static func hiddenStep(phase: ContinuousDictation.Phase?, seconds: Double, silent: Double, soundless: Double,
                           interrupted: Bool) -> HiddenStep {
        switch phase {
        case nil: return .letGo
        case .cancelling: return .cancel
        case .finishing: return .finish
        default: break
        }
        if interrupted { return .end(.interrupted) }
        if silent >= 2 || soundless >= 10 { return .end(.iPhoneStopped) }
        return seconds >= DictationLimits.maximumRecordingSeconds ? .end(.limit) : .goOn
    }

    enum PageEvent { case loadFailed, startTimedOut, startRequested }

    /// Whether to load the hidden mic page again. It has no other way back from a failed load or a
    /// stuck start. A failed load retries itself once, then waits for the next tap on the mic.
    static func reloadsPage(after event: PageEvent, ready: Bool, loading: Bool, failedLoads: Int) -> Bool {
        switch event {
        case .loadFailed: return failedLoads == 1
        case .startTimedOut: return !loading
        case .startRequested: return !ready && !loading
        }
    }

    /// Seconds of speech in a recording, from the RMS of each 100 ms chunk, judged against the
    /// room's own noise floor rather than one fixed level. On Anthony's iPhone the mic runs quiet
    /// (speech peaks near 0.05), so the old fixed 0.01 floor counted 2.5 s of a 72 s reading as
    /// speech and could throw a short, quiet sentence away as silence.
    ///
    /// Threshold = max(0.0015, 3 x noise), noise = 10th-percentile chunk RMS capped at 0.002, so a
    /// recording that is speech from the first chunk still has a threshold of at most 0.006.
    static func speechSeconds(chunkRMS: [Double]) -> (seconds: Double, threshold: Double, noise: Double) {
        guard !chunkRMS.isEmpty else { return (0, 0, 0) }
        let sorted = chunkRMS.sorted()
        let noise = min(sorted[Int(Double(sorted.count - 1) * 0.1)], 0.002)
        let threshold = max(0.0015, noise * 3)
        let voiced = chunkRMS.filter { $0 >= threshold }.count
        return (Double(voiced) * 0.1, threshold, noise)
    }
}
