import Foundation
import Observation

/// What each app does in its own way for a record.
@MainActor
public protocol RecordActions: AnyObject {
    var playingHistoryID: String? { get }
    /// Plays or stops a saved recording. Returns the reason when it cannot play.
    func togglePlayback(for item: HistoryItem) -> String?
    func retryRecording(id: String) async -> RetryResult
    func copyText(_ text: String)
}

public enum RetryResult: Equatable, Sendable {
    /// Transcribed, with what to say about its style, if anything.
    case done(notice: String?)
    /// The reason it still could not be transcribed.
    case failed(String)
}

/// Something deleted that can still come back.
public enum PendingDelete: Equatable, Sendable {
    case record(FlowRecord), snippet(SnippetEntry), word(VocabEntry), style(ToneProfile)

    public var message: String {
        switch self {
        case .record(let record): record.isTitled ? "Note deleted" : "Dictation deleted"
        case .snippet: "Snippet deleted"
        case .word: "Word removed"
        case .style: "Style deleted"
        }
    }

    /// Tells one delete from the next of the same kind.
    public var id: String {
        switch self {
        case .record(let record): "\(record.id)"
        case .snippet(let snippet): "snippet \(snippet.id)"
        case .word(let word): "word \(word.id)"
        case .style(let style): "style \(style.id)"
        }
    }

    var recordID: FlowRecord.ID? { if case .record(let record) = self { record.id } else { nil } }
}

/// What a search found. A meeting opens at the passage with the words.
public struct RecordMatches: Equatable, Sendable {
    public var rows: [FlowRecord] = []
    var passages: [UUID: UUID] = [:]
    public init() {}
    init(rows: [FlowRecord], passages: [UUID: UUID]) { (self.rows, self.passages) = (rows, passages) }

    public func passage(of meeting: UUID) -> UUID? { passages[meeting] }
}

/// A Quick Note while it is being edited.
public struct NoteDraft: Equatable, Sendable {
    public let original: QuickNote
    public var edited: QuickNote
    /// Not in the database yet. It is saved once it has words.
    public var isNew = false

    var isChanged: Bool { isNew || edited != original }
    public var isBlank: Bool { (edited.title + edited.body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// A new note is saved once it has words. One that exists can be emptied.
    var isWaitingForWords: Bool { isNew && isBlank }
}

/// Records on one device: the list, its search and filter, the open item and everything not saved yet.
/// Views come and go when a phone folds or a window closes. Nothing the person typed lives in them.
@MainActor
@Observable
public final class RecordsModel {
    // MARK: List

    public var filter: RecordFilter = .all {
        didSet {
            guard filter != oldValue else { return }
            showsAttention = false
            rebuild()
        }
    }
    public var query = "" {
        didSet {
            guard query != oldValue else { return }
            if !query.isEmpty { showsAttention = false }
            search(after: .milliseconds(200))
        }
    }
    public private(set) var rows: [FlowRecord] = []
    public private(set) var history: [HistoryItem] = []
    public private(set) var notes: [QuickNote] = []
    public private(set) var meetings: [MeetingListing] = []
    /// Kept whole for search and Ask.
    public private(set) var meetingRecords: [MeetingRecord] = []
    public private(set) var meetingsLoaded = false
    public private(set) var meetingsProblem: String?
    /// Older dictations are still in the database.
    public private(set) var hasMore = false
    public private(set) var isSearching = false
    /// Recordings that wait for the person, however old.
    public private(set) var attention: [HistoryItem] = []
    /// Lists only those, until the person asks for everything again.
    public private(set) var showsAttention = false
    /// The newest items for Home, without those it already lists as needing attention.
    public private(set) var recent: [FlowRecord] = []
    /// Changes whenever history is read again.
    public private(set) var historyRevision = 0

    // MARK: Open item

    public var selection: FlowRecord.ID? {
        didSet {
            guard selection != oldValue else { return }
            // Going to another place closes nothing.
            guard !isEntering else { return refreshOpened() }
            asking = false
            if let oldValue { leave(oldValue) }
            refreshOpened()
        }
    }
    public private(set) var opened: FlowRecord?
    /// The recording a voice note came from, for Play and Original.
    public private(set) var openedRecording: HistoryItem?
    /// Records whose original words are on screen instead of the polished ones.
    public var showingOriginal: Set<FlowRecord.ID> = []
    /// Ask AI is on screen in place of an item.
    public private(set) var asking = false

    /// What the page beside or over the list shows.
    public enum Page: Equatable, Sendable { case ask, record(FlowRecord) }

    public var page: Page? { asking ? .ask : opened.map(Page.record) }

    // MARK: Not saved yet

    public private(set) var noteDrafts: [String: NoteDraft] = [:]
    /// A note whose saved version changed underneath the one being edited.
    public var conflictedNoteID: String?
    /// Edited words of a dictation. The dictation itself never changes.
    public private(set) var textDrafts: [String: String] = [:]
    /// Snippets being edited, by ID. An edit left with Back waits here, and one whose snippet is deleted
    /// waits until the delete is carried out.
    public var snippetDrafts: [String: SnippetDraft] = [:]
    /// Styles being edited, by ID, kept in the same way.
    public var styleDrafts: [String: StyleDraft] = [:]
    /// The words a style made of a dictation. Until they are edited, the next style starts from what was said.
    private var styledTexts: [String: String] = [:]
    /// What the wand did last to the words of an item that is open, so its Undo leads back to the person's own words.
    private var wandEdits: [FlowRecord.ID: WandEdit] = [:]
    private struct WandEdit {
        let before: String, after: String
        /// The recording of a voice note as it was, because it is saved together with the note.
        var recording: HistoryItem?
    }
    /// A rewritten note, shown before it replaces anything.
    public private(set) var proposal: Proposal?
    /// Clean up as this device does it. The apps add their spelling correction.
    @ObservationIgnored public var cleaner: @MainActor (_ text: String, _ protected: Set<String>) async -> String = { text, _ in LocalCleanup.clean(text, endsText: true) }
    public var instruction = ""
    public var teaching: Teaching?
    /// AI summaries cost money, so one is kept while the app runs, and one that is on its way is not asked
    /// for twice. They live here because folding the phone builds the page again.
    public private(set) var summaries: [UUID: MeetingSummary] = [:]
    public private(set) var summarizing: Set<UUID> = []
    public private(set) var summaryProblems: [UUID: String] = [:]
    public private(set) var pendingDelete: PendingDelete?

    public private(set) var retryingIDs: Set<String> = []
    public private(set) var rewritingID: FlowRecord.ID?
    /// The outcome of the last action, shown with its record.
    public private(set) var outcome: Outcome?
    /// Something that could not be saved or removed.
    public var problem: String?

    #if os(iOS)
    /// Where the person was typing, so the same place has the cursor after the phone folds.
    public var typing: Typing?

    public struct Typing: Equatable, Sendable {
        public enum Field: Hashable, Sendable { case title, body }
        public var record: FlowRecord.ID
        public var field: Field
        public var caret: Range<Int>?
    }
    #endif

    public struct Outcome: Equatable, Sendable {
        public let recordID: FlowRecord.ID
        public let text: String
        public let isProblem: Bool
    }

    public struct Proposal: Sendable {
        public let recordID: FlowRecord.ID
        /// The words on the page when the style was tapped. If they change, nothing is replaced.
        let source: String
        public let text: String
        public let notice: String
        /// Set when the page still showed what was said, or what the wand made of it. For a voice note it is the
        /// recording to save, whose Original stays.
        let spoken: HistoryItem?
    }

    public struct Teaching: Equatable, Sendable {
        public let itemID: String
        public var heard = ""
        public var correct = ""

        public init(itemID: String) { self.itemID = itemID }

        var canSave: Bool { ![heard, correct].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    }

    /// Ask AI, over the same records.
    @ObservationIgnored public private(set) lazy var assistant = AskModel(records: self)

    // MARK: Collaborators

    public let database: FlowDatabase
    public let archive: MeetingArchive
    @ObservationIgnored public weak var actions: (any RecordActions)?
    /// A meeting still being recorded or recovered cannot be deleted. Throws to refuse.
    @ObservationIgnored public var beforeMeetingDelete: @MainActor (UUID) async throws -> Void = { _ in }
    /// False while Undo cannot be seen, for example behind a recording.
    @ObservationIgnored public var canFinishDelete: @MainActor () -> Bool = { true }
    /// Runs after a change is written, for example to sync it.
    @ObservationIgnored public var onChange: () -> Void = {}

    private let coordinator: DictationCoordinator
    private let pageSize: Int
    private let autosaveDelay: Duration
    private let undoTime: Duration
    private var limit: Int
    private var found: Found?
    private var meetingHits: [UUID: UUID] = [:]
    private var searching: Task<Void, Never>?
    private var draftSaves: [String: Task<Void, Never>] = [:]
    private var deletion: Task<Void, Never>?

    /// What waits in a place while the person is in another one.
    private struct Place {
        var selection: FlowRecord.ID?
        var asking = false
        var query = ""
        var found: Found?
        var showsAttention = false
        var teaching: Teaching?
        var instruction = ""
        var outcome: Outcome?
        #if os(iOS)
        var typing: Typing?
        #endif

        var isOpen: Bool { selection != nil || asking }
    }

    private var places: [RecordFilter: Place] = [:]
    private var isEntering = false

    private struct Found {
        var query: String
        var history: [HistoryItem]
        var hits: [UUID: UUID]
    }

    public init(coordinator: DictationCoordinator, archive: MeetingArchive, pageSize: Int = 250,
                autosaveDelay: Duration = .seconds(1.2), undoTime: Duration = .seconds(8)) {
        self.coordinator = coordinator
        self.database = coordinator.database
        self.archive = archive
        self.pageSize = pageSize
        self.autosaveDelay = autosaveDelay
        self.undoTime = undoTime
        limit = pageSize
        // The app ended before a delete was carried out.
        try? database.restorePendingDeletes()
    }

    // MARK: - Loading

    public func reload() {
        // A delete or an Undo that could not be written must not keep a visible recording from being sent.
        for id in database.pendingDeleteIDs() where pendingDelete?.recordID != .dictation(id) {
            try? database.clearPendingDelete(id: id)
        }
        history = database.listHistory(limit: limit)
        hasMore = history.count == limit
        notes = database.listNotes()
        attention = readAttention()
        if attention.isEmpty { showsAttention = false }
        historyRevision += 1
        refreshRows()
        refreshOpened()
        forgetAnswers()
    }

    /// A recording that failed on another device has its audio there, so only that device can retry it.
    private func readAttention() -> [HistoryItem] {
        database.historyNeedingAttention().filter { $0.state != .failedRetryable || $0.audioRelPath != nil }
    }

    /// How many recordings wait right now, also while no window has loaded the list.
    public func waitingCount() -> Int { readAttention().count }

    /// Reads the next older dictations. Called when the end of the list is near.
    public func loadMore() {
        guard hasMore, query.isEmpty else { return }
        limit += pageSize
        reload()
    }

    public func reloadMeetings() async {
        do {
            let records = try await archive.records()
            if records != meetingRecords || !meetingsLoaded {
                let listings = await Task.detached { records.map(MeetingListing.init) }.value
                meetingRecords = records
                meetings = listings
                forgetMissingMeetings()
            }
            meetingsProblem = nil
        } catch { meetingsProblem = error.localizedDescription }
        meetingsLoaded = true
        refreshRows()
        refreshOpened()
        forgetAnswers()
    }

    /// An answer of Ask AI does not outlive a record it came from, on either device and with its page closed.
    private func forgetAnswers() {
        Task { [weak self] in
            guard let self else { return }
            await assistant.forgetMissing()
            withExtendedLifetime(self) {} // The assistant does not keep it alive.
        }
    }

    /// Goes by the words typed and not by the last result, so a search still running starts over with the new items.
    private func refreshRows() {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { rebuild() } else { search(after: .zero) }
    }

    private func search(after pause: Duration) {
        searching?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            found = nil
            isSearching = false
            rebuild()
            return
        }
        isSearching = true
        let database = database
        let records = meetingRecords
        searching = Task { [weak self] in
            // Wait for a pause in typing.
            if pause > .zero { do { try await Task.sleep(for: pause) } catch { return } }
            let result = await Task.detached {
                Found(query: text, history: database.searchHistory(text), hits: Self.hits(text, in: records))
            }.value
            guard let self, !Task.isCancelled else { return }
            found = result
            isSearching = false
            rebuild()
        }
    }

    /// Everything with these words, newest first, without touching the list. Nothing leaves the device.
    public func find(_ text: String) async -> RecordMatches {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return RecordMatches() }
        let database = database, records = meetingRecords, notes = notes, meetings = meetings, hidden = pendingDelete?.recordID
        return await Task.detached {
            let hits = Self.hits(text, in: records)
            let rows = RecordList.results(filter: .all, query: text, notes: notes, dictations: database.searchHistory(text),
                                          meetings: meetings.filter { hits[$0.id] != nil })
            return RecordMatches(rows: rows.filter { $0.id != hidden }, passages: hits)
        }.value
    }

    /// Meetings with every word of the query, and the first passage that has one of them.
    nonisolated static func hits(_ query: String, in records: [MeetingRecord]) -> [UUID: UUID] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return records.reduce(into: [:]) { hits, record in
            let texts = record.segments.map { [$0.speaker, $0.text].compactMap(\.self).joined(separator: " ") }
            guard words.allSatisfy({ word in
                record.title.localizedStandardContains(word) || record.thoughts?.localizedStandardContains(word) == true || texts.contains { $0.localizedStandardContains(word) }
            }) else { return }
            let first = texts.firstIndex { text in words.contains { text.localizedStandardContains($0) } }
            // A match in the title alone opens at the top.
            hits[record.id] = first.map { record.segments[$0].id } ?? record.id
        }
    }

    private func rebuild() {
        let hidden = pendingDelete?.recordID
        let waiting = Set(attention.map(\.id))
        recent = Array(RecordList.rows(filter: .all, notes: notes, dictations: history, meetings: meetings, complete: !hasMore)
            .lazy.filter { record in
                if case .dictation(let item) = record, waiting.contains(item.id) { return false }
                return record.id != hidden
            }.prefix(5))
        let next = visibleRows(filter: filter, found: found, showsAttention: showsAttention)
        if next != rows { rows = next }
    }

    private func visibleRows(filter: RecordFilter, found: Found?, showsAttention: Bool) -> [FlowRecord] {
        let all: [FlowRecord]
        if showsAttention {
            all = attention.map(FlowRecord.dictation)
        } else if let found {
            all = RecordList.results(filter: filter, query: found.query, notes: notes, dictations: found.history,
                                     meetings: meetings.filter { found.hits[$0.id] != nil })
        } else {
            all = RecordList.rows(filter: filter, notes: notes, dictations: history, meetings: meetings, complete: !hasMore)
        }
        guard let hidden = pendingDelete?.recordID else { return all }
        return all.filter { $0.id != hidden }
    }

    // MARK: - Opening

    public func open(_ id: FlowRecord.ID) {
        if case .meeting(let meeting) = id { meetingHits = found?.hits[meeting].map { [meeting: $0] } ?? [:] }
        selection = id
    }

    /// Opens a meeting at one passage.
    public func open(meeting: UUID, at segment: UUID) {
        selection = .meeting(meeting)
        meetingHits = [meeting: segment]
    }

    /// The record an answer came from, if it is still there.
    public func record(_ source: AskSource) -> FlowRecord? {
        switch source.recordID {
        case nil: nil
        case .note(let id): notes.first { $0.id == id }.map(FlowRecord.note)
        case .dictation(let id): (history.first { $0.id == id } ?? database.historyItem(id: id)).flatMap { $0.deletedAt == nil ? .dictation($0) : nil }
        case .meeting(let id): meetings.first { $0.id == id }.map(FlowRecord.meeting)
        }
    }

    func open(_ source: AskSource) {
        guard let record = record(source) else { return problem = "This record is gone." }
        if case .meeting(let meeting) = record, let passage = source.passage { open(meeting: meeting.id, at: passage) } else { open(record.id) }
    }

    func startPassage(of meeting: UUID) -> UUID? { meetingHits[meeting] }

    public func ask() {
        selection = nil
        asking = true
    }

    public func close() {
        selection = nil
        asking = false
    }

    /// Shows one kind of record from the top, for a link or a shortcut.
    public func show(_ filter: RecordFilter) {
        query = ""
        self.filter = filter
        showsAttention = false
        rebuild()
        close()
    }

    /// Lists the recordings that wait, or opens the only one.
    public func showAttention(in place: RecordFilter = .all) {
        show(place)
        guard !attention.isEmpty else { return }
        if attention.count == 1 { return open(.dictation(attention[0].id)) }
        showsAttention = true
        rebuild()
    }

    public func showEverything() {
        showsAttention = false
        rebuild()
    }

    private func refreshOpened() {
        let next: FlowRecord? = switch selection {
        case nil: nil
        case .note(let id): (notes.first { $0.id == id } ?? noteDrafts[id]?.original).map(FlowRecord.note)
        case .dictation(let id):
            (history.first { $0.id == id } ?? database.historyItem(id: id)).flatMap { $0.deletedAt == nil ? .dictation($0) : nil }
        case .meeting(let id): meetings.first { $0.id == id }.map(FlowRecord.meeting)
        }
        if next != opened { opened = next }
        var recording: HistoryItem?
        if case .note(let id) = selection, next != nil {
            recording = history.first { $0.id == id } ?? database.historyItem(id: id)
            if recording?.deletedAt != nil { recording = nil }
        }
        if recording != openedRecording { openedRecording = recording }
        // It was deleted, here or on another device.
        if selection != nil, next == nil { selection = nil }
    }

    private func leave(_ id: FlowRecord.ID) {
        if outcome?.recordID == id { outcome = nil }
        wandEdits[id] = nil
        if proposal?.recordID == id { proposal = nil }
        teaching = nil
        instruction = ""
        #if os(iOS)
        typing = nil
        #endif
        settle(id)
    }

    /// Saves what was typed in a note whose page is closed.
    private func settle(_ id: FlowRecord.ID) {
        guard case .note(let note) = id, let draft = noteDrafts[note] else { return }
        if draft.isNew && draft.isBlank {
            noteDrafts[note] = nil
        } else if saveDraft(note) == .conflict {
            // The page that would ask is gone, and a note deleted elsewhere has no row to come back to.
            saveAsCopy(note)
        }
    }

    // MARK: - Places

    /// Where each kind of record has a place of its own, as on iPhone: goes there and brings back what was
    /// open, searched and half typed. A record of that kind that is open already stays open.
    public func enter(_ place: RecordFilter) {
        guard place != filter else { return }
        let arrived = selection.flatMap { $0.kind == place ? $0 : nil }
        var left = Place(selection: arrived == nil ? selection : nil, asking: asking, query: query, found: found, showsAttention: showsAttention)
        var next = places.removeValue(forKey: place) ?? Place()
        let here = Place(teaching: teaching, instruction: instruction, outcome: outcome)
        let replaced = arrived == nil ? nil : next.selection
        if arrived == nil {
            (left.teaching, left.instruction, left.outcome) = (here.teaching, here.instruction, here.outcome)
        } else {
            next.selection = arrived
            next.asking = false
            (next.teaching, next.instruction, next.outcome) = (here.teaching, here.instruction, here.outcome)
        }
        #if os(iOS)
        if arrived == nil { left.typing = typing } else { next.typing = typing }
        typing = next.typing
        #endif
        places[filter] = left

        isEntering = true
        filter = place
        found = next.found
        query = next.query
        showsAttention = next.showsAttention && !attention.isEmpty
        selection = next.selection
        asking = next.asking
        (teaching, instruction, outcome) = (next.teaching, next.instruction, next.outcome)
        isEntering = false
        refreshRows()
        if let replaced, replaced != arrived { settle(replaced) }
    }

    /// Says how an action went, with its record, also when that waits in a place the person has left.
    private func report(_ news: Outcome) {
        let place = news.recordID.kind
        if selection != news.recordID, places[place]?.selection == news.recordID { places[place]?.outcome = news } else { outcome = news }
    }

    /// The list of a place, also while the person is in another one, so it keeps its scroll position.
    public func rows(in place: RecordFilter) -> [FlowRecord] {
        guard place != filter else { return rows }
        let waiting = places[place]
        return visibleRows(filter: place, found: waiting?.found, showsAttention: waiting?.showsAttention == true && !attention.isEmpty)
    }

    public func query(in place: RecordFilter) -> String { place == filter ? query : places[place]?.query ?? "" }
    public func isOpen(in place: RecordFilter) -> Bool { place == filter ? page != nil : places[place]?.isOpen == true }
    public func page(in place: RecordFilter) -> Page? { place == filter ? page : nil }

    // MARK: - Notes

    public func newNote() {
        let note = QuickNote(title: "", body: "")
        noteDrafts[note.id] = NoteDraft(original: note, edited: note, isNew: true)
        selection = .note(note.id)
        #if os(iOS)
        typing = Typing(record: .note(note.id), field: .body)
        #endif
    }

    public func draft(of note: QuickNote) -> NoteDraft {
        if let draft = noteDrafts[note.id] { return draft }
        let saved = notes.first { $0.id == note.id } ?? note
        return NoteDraft(original: saved, edited: saved)
    }

    /// Edits save themselves shortly after the person stops typing.
    public func editNote(_ draft: NoteDraft) {
        let id = draft.original.id
        noteDrafts[id] = draft.isChanged ? draft : nil
        draftSaves[id]?.cancel()
        draftSaves[id] = Task { [weak self, autosaveDelay] in
            do { try await Task.sleep(for: autosaveDelay) } catch { return }
            guard let self, conflictedNoteID != id else { return }
            saveDraft(id)
        }
    }

    public enum Appended { case added, newNote, failed }

    /// Adds dictated words below what a note says, also while it is being edited. When the note is gone, or
    /// was left before it said anything, the words become a note of their own.
    public func append(_ words: String, toNote id: String) -> Appended {
        guard pendingDelete?.recordID != .note(id), var draft = noteDrafts[id] ?? notes.first(where: { $0.id == id }).map(draft(of:)) else {
            return save(QuickNote(title: "", body: words)) ? .newNote : .failed
        }
        let body = draft.edited.body
        draft.edited.body = body.isEmpty || body.hasSuffix("\n") ? body + words : body + "\n" + words
        editNote(draft)
        // Its page asks about a conflict. Without the page nobody would.
        if selection == .note(id) { saveDraft(id) } else { settle(.note(id)) }
        return .added
    }

    @discardableResult
    private func saveDraft(_ id: String) -> NoteResult? {
        draftSaves[id]?.cancel()
        draftSaves[id] = nil
        guard let draft = noteDrafts[id], !draft.isWaitingForWords else { return nil }
        return commit(draft)
    }

    /// The note changed on another device after this edit began. The page asks what to keep.
    private func isOutdated(_ id: String) -> Bool {
        guard let draft = noteDrafts[id], !draft.isNew else { return false }
        return draft.original != notes.first { $0.id == id }
    }

    public enum NoteResult: Equatable, Sendable { case saved, conflict, failed }

    @discardableResult
    func commit(_ draft: NoteDraft) -> NoteResult {
        var note = draft.edited
        note.updatedAt = Date()
        do {
            if draft.isNew {
                try database.upsertNote(note)
            } else if try !database.replaceNote(note, ifUnchanged: draft.original) {
                conflictedNoteID = note.id
                reload()
                return .conflict
            }
            noteDrafts[note.id] = nil
            reload()
            onChange()
            return .saved
        } catch {
            problem = Self.storageProblem
            return .failed
        }
    }

    /// Before the app leaves the screen or a window closes. An edit that conflicts with a newer version
    /// from another device is kept as a separate note.
    public func saveEverything() {
        commitDelete()
        for id in Array(noteDrafts.keys) {
            draftSaves[id]?.cancel()
            draftSaves[id] = nil
            guard let draft = noteDrafts[id], !draft.isWaitingForWords, commit(draft) == .conflict else { continue }
            saveAsCopy(id)
        }
    }

    /// Keeps the edited words as a new note, for one that changed somewhere else.
    func saveAsCopy(_ id: String) {
        guard let draft = noteDrafts[id] else { return }
        let copy = QuickNote(title: draft.edited.title, body: draft.edited.body, pinned: draft.edited.pinned)
        guard save(copy) else { return }
        noteDrafts[id] = nil
        conflictedNoteID = nil
        if selection == .note(id) { selection = .note(copy.id) }
        if places[.notes]?.selection == .note(id) { places[.notes]?.selection = .note(copy.id) }
    }

    func discardDraft(_ id: String) {
        draftSaves[id]?.cancel()
        noteDrafts[id] = nil
        conflictedNoteID = nil
        refreshOpened()
    }

    public func togglePin(_ note: QuickNote) {
        guard var current = notes.first(where: { $0.id == note.id }) else { return }
        guard !isOutdated(note.id) else { return conflictedNoteID = note.id }
        let original = current
        current.pinned.toggle()
        current.updatedAt = Date()
        do {
            guard try database.replaceNote(current, ifUnchanged: original) else {
                conflictedNoteID = noteDrafts[note.id] == nil ? nil : note.id
                problem = conflictedNoteID == nil ? Self.changedElsewhere : nil
                reload()
                return
            }
            reload()
            // An edit still being typed continues from the pinned version.
            if let draft = noteDrafts[note.id], let saved = notes.first(where: { $0.id == note.id }) {
                var edited = draft.edited
                edited.pinned = saved.pinned
                noteDrafts[note.id] = NoteDraft(original: saved, edited: edited)
            }
            onChange()
        } catch { problem = Self.storageProblem }
    }

    @discardableResult
    private func save(_ note: QuickNote) -> Bool {
        do {
            try database.upsertNote(note)
            reload()
            onChange()
            return true
        } catch {
            problem = Self.storageProblem
            return false
        }
    }

    // MARK: - Dictations

    public func text(of item: HistoryItem) -> String { textDrafts[item.id] ?? item.bestText }
    public func isEdited(_ item: HistoryItem) -> Bool { textDrafts[item.id] != nil }

    /// `nil` goes back to the words as they were.
    public func edit(_ item: HistoryItem, _ text: String?) {
        textDrafts[item.id] = text == item.bestText ? nil : text
        if textDrafts[item.id] != styledTexts[item.id] { styledTexts[item.id] = nil }
    }

    func saveAsNote(_ item: HistoryItem) {
        let text = text(of: item).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let note = QuickNote(title: "", body: text)
        guard save(note) else { return }
        textDrafts[item.id] = nil
        styledTexts[item.id] = nil
        selection = .note(note.id)
        report(Outcome(recordID: .note(note.id), text: "Saved as a note.", isProblem: false))
    }

    /// The words on the page are still what was heard or what a style made of it, so a style can start from
    /// what was said. After an edit it works on the edited words.
    private func isAsSpoken(_ item: HistoryItem) -> Bool {
        item.isSpoken && !item.rawText.isEmpty && FlowRequestState.finished.contains(item.state)
            && textDrafts[item.id] == styledTexts[item.id]
    }

    /// The styles a saved dictation can be written in: those for speaking, then those for finished text.
    public func rewriteStyles(for item: HistoryItem) -> (speaking: [ToneProfile], text: [ToneProfile]) {
        styles(fromSpeech: isAsSpoken(item))
    }

    public func rewriteStyles(for note: QuickNote) -> (speaking: [ToneProfile], text: [ToneProfile]) {
        styles(fromSpeech: rewritable(current(note)) != nil)
    }

    private func styles(fromSpeech: Bool) -> (speaking: [ToneProfile], text: [ToneProfile]) {
        let shown = database.listTones().filter { $0.isShownInPickers && !isLeaving($0) }
        // Exact words and Automatic only mean something for what was said.
        let needSpeech = fromSpeech ? [] : [ToneProfile.exactID, ToneProfile.automaticID]
        return (shown.filter { $0.isForSpeaking && !needSpeech.contains($0.id) }, shown.filter { !$0.isForSpeaking })
    }

    func rewriteStyles(for record: FlowRecord) -> (speaking: [ToneProfile], text: [ToneProfile]) {
        switch record {
        case .dictation(let item): rewriteStyles(for: item)
        case .note(let note): rewriteStyles(for: note)
        case .meeting: ([], [])
        }
    }

    /// Without a writing service the wand only cleans up.
    var canRewrite: Bool { coordinator.vault.loadConfig().hasWritingService }

    // MARK: - Wand

    /// The words on the page of a dictation or note, with edits that are not saved yet.
    func words(of record: FlowRecord) -> String {
        switch record {
        case .dictation(let item): text(of: item)
        case .note(let note): draft(of: current(note)).edited.body
        case .meeting: ""
        }
    }

    /// As it is saved now. The one a view passed in may be older.
    private func current(_ note: QuickNote) -> QuickNote { notes.first { $0.id == note.id } ?? note }

    private func put(_ text: String, in record: FlowRecord) {
        switch record {
        case .dictation(let item): edit(item, text)
        case .note(let note):
            var next = draft(of: current(note))
            next.edited.body = text
            editNote(next)
        case .meeting: break
        }
    }

    /// The person's own words, when the page still shows what the wand made of them.
    private func wandSource(of record: FlowRecord) -> String {
        let now = words(of: record)
        guard let last = wandEdits[record.id], last.after == now else { return now }
        return last.before
    }

    func canUndoWand(_ record: FlowRecord) -> Bool {
        wandEdits[record.id].map { $0.after == words(of: record) } ?? false
    }

    func undoWand(_ record: FlowRecord) {
        guard canUndoWand(record), let last = wandEdits[record.id] else { return }
        outcome = nil
        if let recording = last.recording {
            guard settle(record), save(recording, saying: last.before) else { return }
            reload()
        } else {
            put(last.before, in: record)
        }
        wandEdits[record.id] = nil
    }

    /// The recording behind the words on the page, while they are still what was said or what the wand made of it.
    private func spoken(_ record: FlowRecord) -> HistoryItem? {
        switch record {
        case .dictation(let item): isAsSpoken(item) ? item : nil
        case .note(let note): rewritable(current(note))
        case .meeting: nil
        }
    }

    /// Puts what the wand made on the page and remembers the way back. False when the text changed meanwhile.
    private func apply(_ text: String, spoken: HistoryItem?, to record: FlowRecord) -> Bool {
        let first = wandSource(of: record)
        var recording: HistoryItem?
        switch record {
        case .dictation(let item):
            // Still the spoken words, so the next style can start from what was said.
            if spoken != nil { styledTexts[item.id] = text == item.bestText ? nil : text }
            put(text, in: record)
        case .note(let note):
            if let spoken {
                recording = canUndoWand(record) ? wandEdits[record.id]?.recording : database.historyItem(id: note.id)
                guard settle(record) else { return false }
                guard rewritable(current(note)) != nil else {
                    outcome = Outcome(recordID: record.id, text: Self.changedMeanwhile, isProblem: true)
                    return false
                }
                guard save(spoken, saying: text) else { return false }
            } else {
                put(text, in: record)
            }
        case .meeting: return false
        }
        showingOriginal.remove(record.id)
        wandEdits[record.id] = WandEdit(before: first, after: text, recording: recording)
        return true
    }

    /// A new title that is not saved yet goes first. The note and its recording could not be saved over it.
    private func settle(_ record: FlowRecord) -> Bool {
        guard case .note(let note) = record else { return true }
        switch saveDraft(note.id) ?? .saved {
        case .saved: return true
        case .conflict: outcome = Outcome(recordID: record.id, text: Self.changedMeanwhile, isProblem: true)
        case .failed: outcome = Outcome(recordID: record.id, text: Self.storageProblem, isProblem: true)
        }
        return false
    }

    /// A voice note and its recording change together, so the page keeps its Original and its way back to what was said.
    private func save(_ recording: HistoryItem, saying text: String) -> Bool {
        var item = recording
        item.deliveredText = text
        item.wordCount = text.split(whereSeparator: \.isWhitespace).count
        item.updatedAt = Date()
        do {
            if try coordinator.keep(DictationPipelineResult(item: item, text: text, rawText: item.rawText, polished: true)) { return true }
            outcome = Outcome(recordID: .note(item.id), text: Self.changedMeanwhile, isProblem: true)
        } catch {
            outcome = Outcome(recordID: .note(item.id), text: error.localizedDescription, isProblem: true)
        }
        return false
    }

    private static let changedMeanwhile = "The text changed meanwhile, so nothing was replaced."

    /// Fixes spacing, punctuation, repeated words and obvious typos on this device, at once and with Undo.
    public func cleanUp(_ record: FlowRecord) async {
        let source = words(of: record), id = record.id
        guard rewritingID == nil, !source.isEmpty, pendingDelete?.recordID != id else { return }
        rewritingID = id
        if proposal?.recordID == id { proposal = nil }
        outcome = nil
        defer { rewritingID = nil }
        let spoken = spoken(record)
        let cleaned = await cleaner(source, Set(database.listVocabulary().map { $0.correct.lowercased() }))
        guard selection == id, words(of: record) == source, pendingDelete?.recordID != id else { return }
        guard cleaned != source else {
            outcome = Outcome(recordID: id, text: "Already clean.", isProblem: false)
            return
        }
        if apply(cleaned, spoken: spoken, to: record) { outcome = Outcome(recordID: id, text: "Cleaned up.", isProblem: false) }
        reload()
    }

    /// The recording behind the open note, while the note still says what was dictated. One edited by hand
    /// is never written over.
    func rewritable(_ note: QuickNote) -> HistoryItem? {
        guard let item = openedRecording, item.id == note.id, noteDrafts[note.id] == nil, note.body == item.deliveredText,
              item.isSpoken, !item.rawText.isEmpty, FlowRequestState.finished.contains(item.state) else { return nil }
        return item
    }

    /// Writes a dictation or note in a style, or after an instruction, and shows the result. Nothing on the page changes
    /// before Replace text. Words nobody edited are written from what was said, any others from the page.
    public func rewrite(_ record: FlowRecord, with style: ToneProfile?, instruction: String = "") async {
        let source = words(of: record), id = record.id
        guard rewritingID == nil, !source.isEmpty, pendingDelete?.recordID != id else { return }
        rewritingID = id
        outcome = nil
        if proposal?.recordID == id { proposal = nil }
        defer { rewritingID = nil }
        do {
            let written: String
            var aside: String?
            var spoken = spoken(record)
            if let style, style.isForSpeaking, let item = spoken {
                let result = try await coordinator.restyle(itemID: item.id, styleID: style.id)
                aside = result.styleNotice
                if let notice = aside, result.refusal != nil {
                    report(Outcome(recordID: id, text: notice, isProblem: true))
                    return
                }
                written = result.text
                spoken = result.item
            } else {
                let result = try await coordinator.rewriteSelection(
                    // A style starts from the person's own words, an instruction from the words it is about.
                    selection: style == nil ? source : LocalCleanup.forRewriting(wandSource(of: record)),
                    instruction: instruction, style: style, source: place(of: record)
                )
                guard result.verdict.ok else {
                    report(Outcome(recordID: id, text: result.verdict.message ?? "Nothing changed.", isProblem: true))
                    return reload()
                }
                written = result.rewrittenText
            }
            // The page may wait in a place the person has left. The result waits there too.
            guard selection == id || places[id.kind]?.selection == id else { return }
            guard words(of: record) == source else {
                report(Outcome(recordID: id, text: Self.changedMeanwhile, isProblem: true))
                return
            }
            if written == source {
                report(Outcome(recordID: id, text: "Nothing needed changing.", isProblem: false))
            } else {
                showingOriginal.remove(id)
                let notes = [aside, style?.mayAddWords == true ? "May add words." : nil].compactMap(\.self)
                proposal = Proposal(recordID: id, source: source, text: written,
                                    notice: (["By your writing service."] + notes).joined(separator: " "), spoken: spoken)
            }
        } catch {
            report(Outcome(recordID: id, text: error.localizedDescription, isProblem: true))
        }
        reload()
    }

    private func place(of record: FlowRecord) -> AudioSourceKind {
        if case .dictation(let item) = record { return item.source.isMac ? .macCommand : .iPhoneApp }
        #if os(macOS)
        return .macCommand
        #else
        return .iPhoneApp
        #endif
    }

    func proposal(for id: FlowRecord.ID) -> Proposal? { proposal.flatMap { $0.recordID == id ? $0 : nil } }

    public func dropProposal() { proposal = nil }

    /// Puts the rewritten words on the page, unless it changed since they were asked for.
    public func useProposal() {
        guard let shown = proposal, let record = opened, record.id == shown.recordID else { return }
        proposal = nil
        guard words(of: record) == shown.source, pendingDelete?.recordID != record.id else {
            outcome = Outcome(recordID: record.id, text: Self.changedMeanwhile, isProblem: true)
            return
        }
        if apply(shown.text, spoken: shown.spoken, to: record) {
            var text = "Rewritten."
            if case .note = record, shown.spoken != nil { text = "Rewritten and saved. Original keeps what you said." }
            outcome = Outcome(recordID: record.id, text: text, isProblem: false)
        } else {
            // It could not be saved. The result stays, so it can be tried again.
            proposal = shown
        }
        reload()
    }

    public func retry(_ item: HistoryItem) async {
        let id = FlowRecord.ID.dictation(item.id)
        guard let actions, pendingDelete?.recordID != id, retryingIDs.insert(item.id).inserted else { return }
        let result = await actions.retryRecording(id: item.id)
        retryingIDs.remove(item.id)
        // Deleted while it was being tried again, so how that went no longer matters.
        let isGone = pendingDelete?.recordID == id || database.historyItem(id: item.id)?.deletedAt != nil
        let said: String? = switch result {
        case .done(let notice): notice
        case .failed(let reason): reason
        }
        // The recording has other words now, so Undo changes only the note.
        if case .done = result { wandEdits[.note(item.id)]?.recording = nil }
        if let said, !isGone {
            report(Outcome(recordID: .dictation(item.id), text: said, isProblem: true))
            if selection != .dictation(item.id) { problem = said }
        }
        reload()
    }

    public func play(_ item: HistoryItem) { problem = actions?.togglePlayback(for: item) }

    func startTeaching(_ item: HistoryItem) {
        open(.dictation(item.id))
        teaching = Teaching(itemID: item.id)
    }

    func saveTeaching() {
        guard let teaching, teaching.canSave else { return }
        finishWordDelete()
        do {
            try database.saveLibraryWord(teaching.correct, replacing: teaching.heard)
            self.teaching = nil
            report(Outcome(recordID: .dictation(teaching.itemID), text: "Saved to your words.", isProblem: false))
            onChange()
        } catch { problem = Self.storageProblem }
    }

    // MARK: - Delete

    /// Hides a note or dictation now and removes it a little later, so Undo brings back everything,
    /// with its recording. Meetings ask first instead, because their transcript is only here.
    public func delete(_ record: FlowRecord) {
        switch record {
        case .meeting: return
        case .note(let note):
            // Words still being typed are saved first, so Undo has them. When the note changed on another
            // device in the meantime, its page asks what to keep, and nothing is deleted.
            let saved = isOutdated(note.id) ? .conflict : saveDraft(note.id) ?? .saved
            if saved == .conflict {
                selection = record.id
                conflictedNoteID = note.id
            }
            guard saved == .saved else { return }
            commitDelete()
            if selection == record.id { selection = nil }
            // The version the person saw. A newer one that arrives later is not deleted with it.
            start(.record(notes.first { $0.id == note.id }.map(FlowRecord.note) ?? record))
        case .dictation(let item):
            commitDelete()
            if actions?.playingHistoryID == item.id { _ = actions?.togglePlayback(for: item) }
            do { try database.markPendingDelete(id: item.id) } catch { return problem = Self.deleteProblem }
            if selection == record.id { selection = nil }
            start(.record(record))
        }
    }

    public func delete(_ snippet: SnippetEntry) {
        commitDelete()
        start(.snippet(snippet))
    }

    public func remove(_ word: VocabEntry) {
        commitDelete()
        start(.word(word))
    }

    public func delete(_ style: ToneProfile) {
        guard ToneProfile.original(id: style.id) == nil else { return } // A built-in one can only be hidden.
        commitDelete()
        start(.style(style))
    }

    /// Carries out a waiting word delete before a word is saved or imported, because the new one can take the
    /// place of the one that is leaving.
    public func finishWordDelete() { if case .word = pendingDelete { commitDelete() } }
    /// The same for snippets, whose triggers must stay unique.
    public func finishSnippetDelete() { if case .snippet = pendingDelete { commitDelete() } }

    /// The same for styles.
    func finishStyleDelete() { if case .style = pendingDelete { commitDelete() } }

    public enum SnippetResult: Equatable, Sendable { case saved, conflict, failed }

    /// `overriding` keeps the person's version where it clashes with the stored one.
    public func save(_ draft: StyleDraft, overriding: Bool = false) -> SnippetResult {
        finishStyleDelete()
        do {
            guard try database.saveStyle(draft, overriding: overriding) else { return .conflict }
            onChange()
            return .saved
        } catch { return .failed }
    }

    func setHidden(_ style: ToneProfile, _ hidden: Bool) { changeStyles { try database.setStyleHidden(style.id, hidden) } }
    func reorderStyles(_ ids: [String]) { changeStyles { try database.reorderStyles(ids) } }

    private func changeStyles(_ change: () throws -> Void) {
        do {
            try change()
            onChange()
        } catch { problem = Self.storageProblem }
    }

    /// `overriding` keeps the person's version where it clashes with the stored one.
    public func save(_ draft: SnippetDraft, overriding: Bool = false) -> SnippetResult {
        finishSnippetDelete()
        do {
            guard try database.saveSnippet(draft, overriding: overriding) else { return .conflict }
            onChange()
            return .saved
        } catch { return .failed }
    }

    /// Lists in the library leave out what waits for its delete.
    public func isLeaving(_ snippet: SnippetEntry) -> Bool { if case .snippet(let gone) = pendingDelete { gone.id == snippet.id } else { false } }
    public func isLeaving(_ word: VocabEntry) -> Bool { if case .word(let gone) = pendingDelete { gone.id == word.id } else { false } }

    public func isLeaving(_ style: ToneProfile) -> Bool { if case .style(let gone) = pendingDelete { gone.id == style.id } else { false } }

    private func start(_ delete: PendingDelete) {
        pendingDelete = delete
        attention = readAttention()
        if attention.isEmpty { showsAttention = false }
        rebuild()
        deletion = Task { [weak self, undoTime] in
            // Undo needs its full time on screen, so the wait starts over while something covers it.
            repeat {
                do { try await Task.sleep(for: undoTime) } catch { return }
            } while self?.canFinishDelete() == false
            self?.commitDelete()
        }
    }

    public func undoDelete() {
        deletion?.cancel()
        guard let delete = pendingDelete else { return }
        pendingDelete = nil
        guard case .dictation(let id)? = delete.recordID else { return rebuild() }
        do { try database.clearPendingDelete(id: id) } catch { problem = Self.storageProblem }
        // A transcription may have finished in the meantime.
        reload()
        onChange()
    }

    public func commitDelete() {
        deletion?.cancel()
        guard let delete = pendingDelete else { return }
        pendingDelete = nil
        do {
            switch delete {
            case .record(.note(let shown)):
                noteDrafts[shown.id] = nil
                var note = shown
                note.updatedAt = Date()
                note.deletedAt = note.updatedAt
                if try !database.replaceNote(note, ifUnchanged: shown), database.listNotes().contains(where: { $0.id == shown.id }) {
                    problem = Self.changedElsewhere
                }
            case .record(.dictation(let item)):
                textDrafts[item.id] = nil
                styledTexts[item.id] = nil
                try database.softDeleteHistory(id: item.id)
            case .record(.meeting): break
            case .snippet(let shown):
                if try database.deleteSnippet(ifUnchanged: shown) {
                    snippetDrafts[shown.id] = nil
                } else {
                    problem = "This snippet changed on another device, so it was not deleted."
                }
            case .word(let shown):
                let stored = database.listVocabulary().first { $0.id == shown.id }
                if stored == shown {
                    try database.removeLibraryEntry(shown)
                } else if stored != nil {
                    problem = "This word changed on another device, so it was not removed."
                }
            case .style(let shown):
                if try database.deleteStyle(ifUnchanged: shown) {
                    styleDrafts[shown.id] = nil
                } else {
                    problem = "This style changed on another device, so it was not deleted."
                }
            }
            onChange()
        } catch { problem = Self.deleteProblem }
        reload()
    }

    public func deleteMeeting(_ id: UUID) async throws {
        try await beforeMeetingDelete(id)
        try await archive.delete(id)
        await reloadMeetings()
    }

    /// Nothing quoted from a meeting outlives it.
    private func forgetMissingMeetings() {
        let known = Set(meetingRecords.map(\.id))
        summaries = summaries.filter { known.contains($0.key) }
        summaryProblems = summaryProblems.filter { known.contains($0.key) }
    }

    // MARK: - Meetings and AI

    func summarize(_ record: MeetingRecord, _ provider: @Sendable (MeetingRecord) async throws -> MeetingSummary) async {
        guard summarizing.insert(record.id).inserted else { return }
        summaryProblems[record.id] = nil
        defer { summarizing.remove(record.id) }
        do {
            let summary = try await provider(record)
            if meetingRecords.contains(where: { $0.id == record.id }) { summaries[record.id] = summary }
        } catch {
            if meetingRecords.contains(where: { $0.id == record.id }) { summaryProblems[record.id] = error.localizedDescription }
        }
    }

    /// Why a meeting that is still being recorded or recovered stays.
    public static let meetingInUse = CloudError(
        code: "meeting_in_use", message: "This meeting is still being recorded or recovered. Finish that first.", retryable: true)
    private static let storageProblem = "Your change could not be saved. Check available storage and try again."
    private static let deleteProblem = "It could not be deleted. Try again."
    private static let changedElsewhere = "This note changed on another device. Look at it again before you change it."
}
