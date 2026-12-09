/// The maximum duration of an in-keyboard recording.
enum DictationLimits {
    static let maximumRecordingSeconds: Double = 234

    /// At the cap, the keyboard finishes and transcribes the recording.
    static func reachedCap(elapsed: Double) -> Bool {
        elapsed >= maximumRecordingSeconds
    }
}
