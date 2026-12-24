import PersonalFlowContracts

/// The maximum duration of an in-keyboard recording.
enum DictationLimits {
    static let maximumRecordingSeconds = ContinuousDictation.keyboardMaxSeconds

    /// At the cap, the keyboard finishes and transcribes the recording.
    static func reachedCap(elapsed: Double) -> Bool {
        elapsed >= maximumRecordingSeconds
    }
}
