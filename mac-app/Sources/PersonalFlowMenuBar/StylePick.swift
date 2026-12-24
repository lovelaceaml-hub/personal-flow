/// A style for one dictation.
struct StylePick {
    var id: String?
    /// Chosen in the pill while recording, so it goes when that recording does. One chosen in the menu for the
    /// next dictation waits until a dictation uses it.
    var isForThisRecording = false

    mutating func recordingEnded() {
        if isForThisRecording { self = StylePick() }
    }
}
