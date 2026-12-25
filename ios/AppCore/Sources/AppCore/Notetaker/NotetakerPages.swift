/// Which page of Notetaker lies over the app. A page hides the bars, so it makes room for a note or a dictation.
struct NotetakerPages: Equatable, Sendable {
    enum Sheet: String, Identifiable, Sendable {
        case recording, search, ask
        var id: String { rawValue }
    }

    var open: Sheet?
    /// The page before a meeting made room, and has not been back since. Its title is kept for Record meeting.
    private(set) var isSetAside = false
    /// It made room for a note or dictation, and not because the person went to another place.
    private(set) var waitsForNote = false

    /// Closes the page, so the bar with the timer and Done is seen. A running meeting goes on in its own bar.
    mutating func makeRoom(isPreparing: Bool) {
        if open == .recording, isPreparing { (isSetAside, waitsForNote) = (true, true) }
        open = nil
    }

    /// The person goes to another place, and the page would lie over it. It does not come back by itself.
    mutating func leave(isPreparing: Bool) {
        if open == .recording, isPreparing { (isSetAside, waitsForNote) = (true, false) }
        open = nil
    }

    /// The note or dictation is done. A page opened since then stays, and the other one waits for Record meeting.
    mutating func comeBack() {
        if waitsForNote, open == nil { showRecording() }
    }

    mutating func showRecording() { (open, isSetAside, waitsForNote) = (.recording, false, false) }

    mutating func meetingStarted() { (isSetAside, waitsForNote) = (false, false) }

    /// The meeting stopped by itself. Its bar would lie under the search or Ask AI.
    mutating func meetingStopped() {
        if open == .search || open == .ask { showRecording() }
    }
}
