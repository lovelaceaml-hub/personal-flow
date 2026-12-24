import Foundation

/// One item in Records: a note, a dictation or a meeting.
public enum FlowRecord: Identifiable, Equatable, Sendable {
    case note(QuickNote)
    case dictation(HistoryItem)
    case meeting(MeetingListing)

    /// Says which store an item is in. A voice note and the dictation it came from share their raw ID.
    public enum ID: Hashable, Sendable {
        case note(String), dictation(String), meeting(UUID)

        public var kind: RecordFilter {
            switch self {
            case .note: .notes
            case .dictation: .dictations
            case .meeting: .meetings
            }
        }
    }

    public var id: ID {
        switch self {
        case .note(let note): .note(note.id)
        case .dictation(let item): .dictation(item.id)
        case .meeting(let meeting): .meeting(meeting.id)
        }
    }

    public var date: Date {
        switch self {
        case .note(let note): note.updatedAt
        case .dictation(let item): item.createdAt
        case .meeting(let meeting): meeting.startedAt
        }
    }

    /// Notes and meetings have a name. A dictation is only its words.
    public var isTitled: Bool {
        if case .dictation = self { false } else { true }
    }

    public var title: String {
        switch self {
        case .note(let note): note.displayTitle
        case .dictation(let item): item.bestText.isEmpty ? "Saved recording" : item.bestText
        case .meeting(let meeting): meeting.title
        }
    }

    public var detail: String? {
        switch self {
        case .note(let note): return note.displayDetail
        case .dictation(let item):
            let app = item.appName ?? ""
            return app.isEmpty ? nil : app
        case .meeting(let meeting): return meeting.detail
        }
    }

    /// Where it came from.
    public var symbol: String {
        switch self {
        case .note: "note.text"
        case .dictation(let item): item.source.isMac ? "laptopcomputer" : "iphone"
        case .meeting: "person.2"
        }
    }

    public var sourceLabel: String {
        switch self {
        case .note: "Note"
        case .dictation(let item): item.source.displayLabel
        case .meeting: "Meeting"
        }
    }

    /// What Copy takes. A meeting has to be opened first.
    public var copyText: String? {
        switch self {
        case .note(let note): note.body.isEmpty ? nil : note.body
        case .dictation(let item): item.bestText.isEmpty ? nil : item.bestText
        case .meeting: nil
        }
    }
}

public enum RecordFilter: String, CaseIterable, Identifiable, Sendable {
    case all = "All"
    case notes = "Notes"
    case dictations = "Dictations"
    case meetings = "Meetings"

    public var id: Self { self }
}

/// What a list says about a meeting, worked out once so rows never read a transcript.
public struct MeetingListing: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let title: String
    public let startedAt: Date
    public let detail: String

    public init(_ record: MeetingRecord) {
        id = record.id
        title = record.title
        startedAt = record.startedAt
        let seconds = record.segments.map(\.end).filter(\.isFinite).max() ?? 0
        let actions = MeetingIntelligence.summarize(record).insights.count { $0.kind == .action }
        let length = seconds >= 60 ? "\(Int((seconds / 60).rounded())) min" : seconds > 0 ? "Under a minute" : "No transcript"
        detail = actions == 0 ? length : "\(length) · \(actions) action item\(actions == 1 ? "" : "s")"
    }
}

/// One day in a list of records.
public struct RecordDay: Identifiable, Equatable, Sendable {
    public let title: String
    public internal(set) var records: [FlowRecord]
    /// The first record, because two parts of a list can carry the same title.
    public var id: FlowRecord.ID? { records.first?.id }
}

/// Decides what Records shows and in what order.
public enum RecordList {
    /// `complete` is false while older dictations are not loaded. All then stops at the oldest loaded
    /// one, so a list by date never has a silent hole in it.
    public static func rows(filter: RecordFilter, notes: [QuickNote], dictations: [HistoryItem], meetings: [MeetingListing],
                            complete: Bool = true) -> [FlowRecord] {
        switch filter {
        case .notes: return notes.map(FlowRecord.note) // Pinned first, as the database lists them.
        case .dictations: return dictations.map(FlowRecord.dictation)
        case .meetings: return meetings.map(FlowRecord.meeting)
        case .all:
            // A voice note is listed once, as its note. The recording stays under Dictations.
            let spoken = dictations.filter { $0.state != .savedToNotes }
            let all = merged(notes, spoken, meetings)
            guard !complete, let oldest = dictations.last?.createdAt else { return all }
            return all.filter { $0.date >= oldest }
        }
    }

    /// Search results. A voice note found by its original words is listed as its note.
    public static func results(filter: RecordFilter, query: String, notes: [QuickNote], dictations: [HistoryItem],
                               meetings: [MeetingListing]) -> [FlowRecord] {
        guard filter == .all else {
            return rows(filter: filter, notes: QuickNote.matching(query, in: notes), dictations: dictations, meetings: meetings)
        }
        let spokenIDs = Set(dictations.map(\.id))
        let matching = Set(QuickNote.matching(query, in: notes).map(\.id))
        let found = notes.filter { matching.contains($0.id) || spokenIDs.contains($0.id) }
        let noteIDs = Set(found.map(\.id))
        return merged(found, dictations.filter { !noteIDs.contains($0.id) }, meetings)
    }

    /// The records under the day they are from, in the order they came. Pinned notes stay first, under "Pinned".
    public static func byDay(_ rows: [FlowRecord], now: Date = Date(), calendar: Calendar = .current) -> [RecordDay] {
        var days: [RecordDay] = []
        for row in rows {
            let isPinned = if case .note(let note) = row { note.pinned } else { false }
            let title = isPinned ? "Pinned" : FlowWords.day(row.date, now: now, calendar: calendar)
            if days.last?.title == title { days[days.count - 1].records.append(row) } else { days.append(RecordDay(title: title, records: [row])) }
        }
        return days
    }

    private static func merged(_ notes: [QuickNote], _ dictations: [HistoryItem], _ meetings: [MeetingListing]) -> [FlowRecord] {
        let all = notes.map(FlowRecord.note) + dictations.map(FlowRecord.dictation) + meetings.map(FlowRecord.meeting)
        return all.sorted { $0.date > $1.date }
    }
}

extension HistoryItem {
    /// The words as they were delivered, or as they were heard when nothing was delivered.
    public var bestText: String { deliveredText.isEmpty ? rawText : deliveredText }

    /// There are two versions to compare.
    public var hasOriginal: Bool { !rawText.isEmpty && !deliveredText.isEmpty && rawText != deliveredText }

    /// It waits for the person: speech that is not text yet, or text that may not have arrived.
    public var needsRecovery: Bool { state == .failedRetryable || state == .insertionUncertain }

    /// Why an item needs attention, in the words saved with it.
    public var problem: String? {
        if state == .insertionUncertain { return "This may not have reached the text field. Check there before you copy it." }
        guard state == .failedRetryable || (state == .cancelled && errorCode != nil) else { return nil }
        if let errorMessage, !errorMessage.isEmpty { return errorMessage }
        return state == .failedRetryable ? "Not transcribed yet" : nil
    }

    /// Silence and a dictation cancelled on purpose keep their reason and Retry, but are not problems.
    public var needsAttention: Bool { needsRecovery || needsRetry }

    /// The one status a list row carries. Nothing when all went well.
    public var badge: String? {
        if needsRetry { return "Not transcribed" }
        switch state {
        case .insertionUncertain: return "May not have arrived"
        case .failedRetryable: return errorCode == "no_speech" ? "No words heard" : "Not transcribed"
        case .cancelled: return "Cancelled"
        case .recording, .saved, .transcribing, .polishing: return bestText.isEmpty ? "In progress" : nil
        case .delivered, .savedToNotes: return nil
        }
    }
}

extension QuickNote {
    /// The title, or the first line when it has none.
    public var displayTitle: String {
        if !title.trimmed.isEmpty { return title }
        let first = body.trimmed.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        return first.isEmpty ? "New note" : first
    }

    /// The words after the title. A spoken note takes its title from its first words, so those are not said twice.
    var displayDetail: String? {
        let text = body.trimmed
        let title = displayTitle.trimmed
        let rest = text.hasPrefix(title) ? String(text.dropFirst(title.count)) : text
        let cleaned = rest.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".,;:")))
        return cleaned.isEmpty ? nil : String(cleaned.prefix(200))
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
