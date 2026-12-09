/// The maximum duration of an in-keyboard recording.
public enum DictationLimits {
    public static let maximumRecordingSeconds: Double = 234

    /// At the cap, the keyboard finishes and transcribes the recording.
    public static func reachedCap(elapsed: Double) -> Bool {
        elapsed >= maximumRecordingSeconds
    }
}
