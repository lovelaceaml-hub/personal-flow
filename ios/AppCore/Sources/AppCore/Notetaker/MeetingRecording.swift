import AVFoundation
import PersonalFlowContracts

struct MeetingJournal: Codable {
    struct Chunk: Codable, Equatable {
        var filename: String
        var start: TimeInterval
        var duration: TimeInterval
    }
    var record: MeetingRecord
    var chunks: [Chunk] = []
    var activeFile: String?
    var activeStart: TimeInterval = 0
}

/// One meeting's audio and progress on disk, from the first word until its transcript is in the library.
/// Every step is written down first, so a crash costs at most the part being recorded.
@MainActor
final class MeetingRecording: Identifiable {
    /// Shorter parts hold no words, and providers refuse them.
    static let minimumSeconds = 0.3

    nonisolated let id: UUID
    private(set) var journal: MeetingJournal
    private let folder: URL
    private let unreadable: URL

    /// Meetings wait in `Meetings in Progress`, one folder each. Audio that cannot be read moves to
    /// `Unreadable Meeting Audio`. Earlier versions kept a single meeting in `MeetingCapture`.
    private static func inProgress(_ root: URL) -> URL { root.appendingPathComponent("Meetings in Progress", isDirectory: true) }

    private init(folder: URL, root: URL, journal: MeetingJournal) {
        id = journal.record.id
        self.folder = folder
        self.journal = journal
        unreadable = root.appendingPathComponent("Unreadable Meeting Audio/\(journal.record.id.uuidString)", isDirectory: true)
    }

    convenience init(title: String, root: URL) throws {
        let journal = MeetingJournal(record: MeetingRecord(title: title))
        self.init(folder: Self.inProgress(root).appendingPathComponent(journal.record.id.uuidString, isDirectory: true),
                  root: root, journal: journal)
        try Self.prepare(folder)
    }

    /// Meetings that were never saved, newest first.
    static func unfinished(in root: URL) -> [MeetingRecording] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: inProgress(root), includingPropertiesForKeys: nil)) ?? []
        return (folders + [root.appendingPathComponent("MeetingCapture", isDirectory: true)])
            .compactMap { folder in
                guard let data = try? Data(contentsOf: folder.appendingPathComponent("journal.json")),
                      let journal = try? JSONDecoder().decode(MeetingJournal.self, from: data) else { return nil }
                return MeetingRecording(folder: folder, root: root, journal: journal)
            }
            .sorted { $0.journal.record.startedAt > $1.journal.record.startedAt }
    }

    private static func prepare(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private func persist() throws {
        try JSONEncoder().encode(journal).write(to: folder.appendingPathComponent("journal.json"),
                                                options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    // MARK: - What the person types

    /// The title and the thoughts typed during the meeting. They are saved with it.
    func write(title: String, thoughts: String) throws {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let kept = thoughts.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : thoughts
        guard journal.record.title != title || journal.record.thoughts != kept else { return }
        if !title.isEmpty { journal.record.title = title }
        journal.record.thoughts = kept
        try persist()
    }

    // MARK: - Capture

    func newPartURL() -> URL { folder.appendingPathComponent(UUID().uuidString + ".wav") }

    /// Notes that `url` is about to be recorded.
    func beginPart(_ url: URL, at start: TimeInterval) throws {
        journal.activeFile = url.lastPathComponent
        journal.activeStart = start
        try persist()
    }

    /// Records a finished part, and the one that follows it without a gap.
    func finishPart(_ audio: CapturedAudio?, next: URL? = nil) throws {
        let start = journal.activeStart
        if let audio {
            if audio.seconds >= Self.minimumSeconds {
                journal.chunks.append(.init(filename: audio.url.lastPathComponent, start: start, duration: audio.seconds))
            } else {
                try? FileManager.default.removeItem(at: audio.url)
            }
        }
        journal.activeFile = next?.lastPathComponent
        journal.activeStart = start + (audio?.seconds ?? 0)
        try persist()
    }

    // MARK: - Saving

    /// Turns the saved parts into transcript segments and returns how many could not be read. Those
    /// are set aside so the rest can be saved. Throws, keeping everything for another try, when the
    /// problem is not the audio, such as no connection or a rejected key.
    func transcribe(using transcribe: (URL) async throws -> String) async throws -> Int {
        // A crash leaves the part being recorded open.
        if let name = journal.activeFile {
            let bytes = (try? folder.appendingPathComponent(name).resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            let seconds = Double(max(0, bytes - 44)) / (DictationAudioFormat.sampleRate * 2)
            if seconds >= Self.minimumSeconds {
                journal.chunks.append(.init(filename: name, start: journal.activeStart, duration: seconds))
            }
            journal.activeFile = nil
            try persist()
        }

        var accepted = !journal.record.segments.isEmpty
        var refused: [(chunk: MeetingJournal.Chunk, error: any Error)] = []
        for chunk in journal.chunks {
            let url = folder.appendingPathComponent(chunk.filename)
            do {
                let text = try await transcribe(url).trimmingCharacters(in: .whitespacesAndNewlines)
                // An unfinished file reads as silence. Only audio that was really heard is finished with.
                guard !text.isEmpty || Self.isReadable(url) else {
                    throw CloudError(code: "audio_invalid", message: "This audio could not be read.", retryable: false)
                }
                accepted = true
                if !text.isEmpty {
                    journal.record.segments.append(MeetingSegment(start: chunk.start, end: chunk.start + chunk.duration, text: text))
                }
                try finish(chunk)
                try? FileManager.default.removeItem(at: url)
            } catch let error as CloudError where error.code == "audio_invalid" || error.code == "bad_request" {
                refused.append((chunk, error))
            }
        }
        for (chunk, error) in refused {
            let url = folder.appendingPathComponent(chunk.filename)
            // Good audio refused when nothing else was accepted means the settings are wrong, not the file.
            guard accepted || !Self.isReadable(url) else { throw error }
            try Self.prepare(unreadable)
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.moveItem(at: url, to: unreadable.appendingPathComponent(chunk.filename))
            }
            try finish(chunk)
        }
        return refused.count
    }

    private func finish(_ chunk: MeetingJournal.Chunk) throws {
        journal.chunks.removeAll { $0 == chunk }
        try persist()
    }

    private static func isReadable(_ url: URL) -> Bool {
        ((try? AVAudioFile(forReading: url))?.length ?? 0) > 0
    }

    /// Deletes the audio and progress, after saving or when the person discards the meeting.
    func remove() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }
}

/// Decides how a meeting answers a call, a new microphone or an audio reset.
enum MeetingPolicy {
    enum Event: Equatable, Sendable {
        case interrupted
        /// iOS often says "ended" without its advice to resume, or says nothing at all.
        case interruptionEnded
        case becameActive
        case audioReset
        /// AirPods connected or removed, or another change to the input format.
        case inputChanged
    }

    enum State: Equatable, Sendable {
        case idle, recording, paused
        /// Paused by a call or another app, not by the person.
        case interrupted
    }

    enum Response: Equatable, Sendable {
        case ignore, pause, resume, restart, rebuildInput
    }

    static func response(to event: Event, in state: State) -> Response {
        switch (event, state) {
        case (.interrupted, .recording): .pause
        case (.interruptionEnded, .interrupted), (.becameActive, .interrupted): .resume
        case (.audioReset, .recording): .restart
        case (.inputChanged, .recording): .rebuildInput
        default: .ignore
        }
    }

    /// Below this a recording was probably started by mistake, so Stop asks whether to keep it.
    static let shortSeconds = 20.0

    static func asksToKeep(seconds: TimeInterval) -> Bool { seconds < shortSeconds }

    enum Alert: Equatable, Sendable {
        case none, recordingStopped, clear
    }

    /// The phone is usually locked or in another app during a meeting, so a recording that stops by
    /// itself is announced, and the notice goes away once it no longer applies.
    static func alert(from old: State, to new: State) -> Alert {
        switch (old, new) {
        case (.interrupted, .interrupted): .none
        case (_, .interrupted): .recordingStopped
        case (.interrupted, _): .clear
        default: .none
        }
    }
}
