import Foundation
import SQLite3
import Testing
@testable import PersonalFlowContracts

@MainActor
@Suite("Records model")
struct RecordsModelTests {
    @MainActor
    private final class Actions: RecordActions {
        var playingHistoryID: String?
        var retried: [String] = []
        var failure: String?
        var notice: String?
        var copied: String?
        var duringRetry: (@MainActor () -> Void)?
        func togglePlayback(for item: HistoryItem) -> String? {
            playingHistoryID = playingHistoryID == item.id ? nil : item.id
            return nil
        }
        func retryRecording(id: String) async -> RetryResult {
            retried.append(id)
            duringRetry?()
            return failure.map(RetryResult.failed) ?? .done(notice: notice)
        }
        func copyText(_ text: String) { copied = text }
    }

    /// Autosave and Undo never run out unless a test asks for it, so a slow machine cannot change a result.
    private func withModel(pageSize: Int = 250, autosave: Duration = .seconds(600), undo: Duration = .seconds(600),
                           _ body: (RecordsModel, FlowDatabase, Actions) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-records-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try FlowDatabase(rootDirectory: root)
        let vault = KeychainVault(backend: FlakyKeychain(CloudConfig()), accessGroup: nil)
        let coordinator = DictationCoordinator(database: database, vault: vault, transport: ScriptedTransport { _ in
            throw URLError(.notConnectedToInternet)
        })
        let model = RecordsModel(coordinator: coordinator, archive: MeetingArchive(directory: root, profileID: UUID()),
                                 pageSize: pageSize, autosaveDelay: autosave, undoTime: undo)
        let actions = Actions()
        model.actions = actions
        try await body(model, database, actions)
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<2000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    private func add(_ database: FlowDatabase, _ id: String, _ text: String = "Words", audio: String? = nil, ago: Double = 0,
                     state: FlowRequestState = .delivered) throws {
        try database.upsertHistory(HistoryItem(id: id, source: .iPhoneKeyboard, state: state, rawText: text, deliveredText: text,
                                               audioRelPath: audio, createdAt: Date().addingTimeInterval(-ago)))
    }

    @Test func oneSearchCoversNotesDictationsAndMeetings() async throws {
        try await withModel { model, database, _ in
            try add(database, "d", "The porch needs paint")
            try add(database, "x", "Something else")
            try database.upsertNote(QuickNote(id: "n", title: "Porch", body: "Two lamps, no paint"))
            let segment = MeetingSegment(start: 0, end: 5, text: "Hello")
            let passage = MeetingSegment(start: 60, end: 65, text: "Paint the porch after the rain")
            let meeting = MeetingRecord(title: "Repairs", segments: [segment, passage])
            try await model.archive.save(meeting)
            model.reload()
            await model.reloadMeetings()
            #expect(model.rows.count == 4)

            model.query = " paint porch "
            try await until { !model.isSearching && model.rows.count == 3 }
            #expect(Set(model.rows.map(\.id)) == [.dictation("d"), .note("n"), .meeting(meeting.id)])
            model.filter = .meetings
            #expect(model.rows.map(\.id) == [.meeting(meeting.id)])
            model.open(.meeting(meeting.id))
            #expect(model.startPassage(of: meeting.id) == passage.id, "Opens where the words were said")

            // A sync while searching keeps the search.
            model.reload()
            try await until { !model.isSearching }
            #expect(model.rows.map(\.id) == [.meeting(meeting.id)])
            model.query = ""
            model.filter = .all
            #expect(model.rows.count == 4)
        }
    }

    @Test func aLongListLoadsInPagesAndStillOpensAnOldItem() async throws {
        try await withModel(pageSize: 10) { model, database, _ in
            for index in 0..<25 { try add(database, "h\(index)", ago: Double(index) * 60) }
            model.reload()
            #expect(model.rows.count == 10 && model.hasMore)
            model.open(.dictation("h24"))
            #expect(model.opened?.id == .dictation("h24"))
            model.loadMore()
            model.loadMore()
            #expect(model.rows.count == 25 && !model.hasMore)
        }
    }

    @Test func undoBringsBackADictationWithItsRecording() async throws {
        try await withModel { model, database, actions in
            let audio = database.recordingsDirectory.appendingPathComponent("a.wav")
            try testWAV(seconds: 1).write(to: audio)
            try add(database, "a", audio: "a.wav")
            model.reload()
            model.open(.dictation("a"))
            let record = try #require(model.opened)
            actions.playingHistoryID = "a"
            model.delete(record)
            #expect(model.rows.isEmpty && model.recent.isEmpty && model.selection == nil)
            #expect(actions.playingHistoryID == nil)
            model.reload()
            #expect(model.rows.isEmpty, "Hidden while Undo is offered, also after a sync")
            model.undoDelete()
            #expect(model.rows.map(\.id) == [.dictation("a")])
            #expect(database.historyItem(id: "a")?.deletedAt == nil && FileManager.default.fileExists(atPath: audio.path))

            model.delete(record)
            model.saveEverything() // The app leaves the screen.
            #expect(model.pendingDelete == nil && model.rows.isEmpty)
            #expect(database.listHistory().isEmpty && !FileManager.default.fileExists(atPath: audio.path))
        }
    }

    @Test func aDeleteFinishesByItselfAndASecondOneFinishesTheFirst() async throws {
        try await withModel(undo: .milliseconds(30)) { model, database, _ in
            try database.upsertNote(QuickNote(id: "a", title: "A", body: "One"))
            try database.upsertNote(QuickNote(id: "b", title: "B", body: "Two"))
            model.reload()
            let (first, second) = (model.rows[0], model.rows[1])
            model.delete(first)
            model.delete(second)
            #expect(database.listNotes().count == 1)
            try await until { model.pendingDelete == nil }
            #expect(database.listNotes().isEmpty)
        }
    }

    @Test func deletingANoteKeepsItsRecordingUnderDictations() async throws {
        try await withModel { model, database, _ in
            try add(database, "v", "Two lamps", audio: "v.wav", state: .savedToNotes)
            try database.upsertNote(QuickNote(id: "v", title: "Lamps", body: "Two lamps"))
            model.reload()
            model.open(.note("v"))
            #expect(model.openedRecording?.id == "v")
            model.delete(try #require(model.opened))
            model.commitDelete()
            #expect(model.rows.isEmpty)
            model.filter = .dictations
            #expect(model.rows.map(\.id) == [.dictation("v")])
        }
    }

    @Test func aNoteIsSavedWhileTypingAndWhenLeavingIt() async throws {
        try await withModel(autosave: .milliseconds(30)) { model, database, _ in
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "One"))
            model.reload()
            model.open(.note("n"))
            var draft = model.draft(of: model.notes[0])
            draft.edited.body = "One two"
            model.editNote(draft)
            try await until { database.listNotes().first?.body == "One two" }
            #expect(model.noteDrafts.isEmpty && model.selection == .note("n"))
        }
        try await withModel { model, database, _ in
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "One"))
            model.reload()
            model.open(.note("n"))
            var draft = model.draft(of: model.notes[0])
            draft.edited.title = "Plan B"
            model.editNote(draft)
            #expect(database.listNotes().first?.title == "Plan")
            model.close()
            #expect(database.listNotes().first?.title == "Plan B")
        }
    }

    @Test func aNewNoteIsKeptOnlyOnceItHasWords() async throws {
        try await withModel { model, database, _ in
            model.newNote()
            #expect(model.opened?.title == "New note")
            model.close()
            #expect(database.listNotes().isEmpty && model.noteDrafts.isEmpty)
            model.newNote()
            guard case .note(let note)? = model.opened else { Issue.record("No new note"); return }
            var draft = model.draft(of: note)
            draft.edited.body = "Buy lamps"
            model.editNote(draft)
            model.reload() // A sync while typing.
            #expect(model.selection == .note(note.id))
            model.close()
            #expect(database.listNotes().map(\.body) == ["Buy lamps"])
        }
    }

    @Test func anEditNeverOverwritesANewerVersion() async throws {
        try await withModel { model, database, _ in
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "One"))
            model.reload()
            model.open(.note("n"))
            var draft = model.draft(of: model.notes[0])
            draft.edited.body = "Mine"
            model.editNote(draft)
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "From the Mac", updatedAt: Date().addingTimeInterval(60)))
            #expect(model.commit(draft) == .conflict)
            #expect(model.conflictedNoteID == "n")
            #expect(database.listNotes().map(\.body) == ["From the Mac"])
            model.saveAsCopy("n")
            #expect(Set(database.listNotes().map(\.body)) == ["Mine", "From the Mac"])
            #expect(model.conflictedNoteID == nil && model.selection != .note("n"))
        }
    }

    @Test func leavingTheAppKeepsAConflictingEditAsACopy() async throws {
        try await withModel { model, database, _ in
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "One"))
            model.reload()
            model.open(.note("n"))
            var draft = model.draft(of: model.notes[0])
            draft.edited.body = "Mine"
            model.editNote(draft)
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "Theirs", updatedAt: Date().addingTimeInterval(60)))
            model.saveEverything()
            #expect(Set(database.listNotes().map(\.body)) == ["Mine", "Theirs"])
            #expect(model.noteDrafts.isEmpty)
        }
    }

    /// A note open with an edit, and a newer version from another device that this device has already read.
    private func withOutdatedEdit(_ body: (RecordsModel, FlowDatabase) async throws -> Void) async throws {
        try await withModel { model, database, _ in
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "One"))
            model.reload()
            model.open(.note("n"))
            var draft = model.draft(of: model.notes[0])
            draft.edited.body = "Mine"
            model.editNote(draft)
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "Theirs", updatedAt: Date().addingTimeInterval(60)))
            model.reload()
            try await body(model, database)
        }
    }

    @Test func pinAndDeleteAskFirstWhenTheNoteChangedElsewhere() async throws {
        try await withOutdatedEdit { model, database in
            model.togglePin(model.notes[0])
            #expect(model.conflictedNoteID == "n" && !database.listNotes()[0].pinned)
            model.conflictedNoteID = nil
            model.delete(.note(model.notes[0]))
            #expect(model.conflictedNoteID == "n" && model.pendingDelete == nil)
            model.saveEverything()
            #expect(Set(database.listNotes().map(\.body)) == ["Mine", "Theirs"])
        }
    }

    @Test func openingAnotherRecordKeepsAConflictingEditAsACopy() async throws {
        try await withOutdatedEdit { model, database in
            model.close()
            #expect(Set(database.listNotes().map(\.body)) == ["Mine", "Theirs"])
            #expect(model.noteDrafts.isEmpty && model.conflictedNoteID == nil && model.selection == nil)
        }
    }

    @Test func aNewerVersionThatArrivesBeforeADeleteFinishesStays() async throws {
        try await withModel { model, database, _ in
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "One"))
            model.reload()
            model.delete(.note(model.notes[0]))
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "Theirs", updatedAt: Date().addingTimeInterval(60)))
            model.reload()
            model.commitDelete()
            #expect(database.listNotes().map(\.body) == ["Theirs"] && model.problem != nil)
        }
    }

    @Test func aNoteCanBeEmptied() async throws {
        try await withModel { model, database, _ in
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "One"))
            model.reload()
            var draft = model.draft(of: model.notes[0])
            draft.edited.title = ""
            draft.edited.body = ""
            model.editNote(draft)
            model.saveEverything()
            #expect(database.listNotes().map(\.body) == [""])
        }
    }

    @Test func aDeleteWaitsWhileUndoCannotBeSeen() async throws {
        try await withModel(undo: .milliseconds(20)) { model, database, _ in
            try add(database, "d")
            model.reload()
            var asked = 0
            model.canFinishDelete = { asked += 1; return asked > 2 }
            model.delete(.dictation(model.history[0]))
            try await until { model.pendingDelete == nil }
            #expect(asked == 3 && database.listHistory().isEmpty)
        }
    }

    @Test func aFailureOnAnotherDeviceIsListedButIsNotOursToFix() async throws {
        try await withModel { model, database, _ in
            try add(database, "remote", "", state: .failedRetryable)
            model.reload()
            #expect(model.attention.isEmpty && model.waitingCount() == 0)
            #expect(model.recent.map(\.id) == [.dictation("remote")] && model.rows.count == 1)
        }
    }

    @Test func pinningKeepsWordsStillBeingTyped() async throws {
        try await withModel { model, database, _ in
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "One"))
            model.reload()
            let note = model.notes[0]
            var draft = model.draft(of: note)
            draft.edited.body = "One two"
            model.editNote(draft)
            model.togglePin(note)
            #expect(database.listNotes().first?.pinned == true)
            #expect(model.draft(of: model.notes[0]).edited.body == "One two")
            model.saveEverything()
            #expect(database.listNotes().map(\.body) == ["One two"] && database.listNotes()[0].pinned)
        }
    }

    @Test func editedWordsWaitUntilTheyAreSavedAsANote() async throws {
        try await withModel { model, database, _ in
            try add(database, "d", "Hello there")
            model.reload()
            model.open(.dictation("d"))
            let item = model.history[0]
            model.edit(item, "Hello you")
            model.close()
            #expect(model.text(of: item) == "Hello you")
            #expect(database.historyItem(id: "d")?.deliveredText == "Hello there")
            model.saveAsNote(item)
            #expect(database.listNotes().map(\.body) == ["Hello you"])
            #expect(model.selection == .note(database.listNotes()[0].id) && !model.isEdited(item))
        }
    }

    @Test func attentionListsWhatWaitsHoweverOldAndRetryReportsWhy() async throws {
        try await withModel(pageSize: 5) { model, database, actions in
            for index in 0..<8 { try add(database, "h\(index)", ago: Double(index)) }
            try add(database, "old", "", audio: "old.wav", ago: 9000, state: .failedRetryable)
            model.reload()
            #expect(model.attention.map(\.id) == ["old"] && model.recent.count == 5)
            model.showAttention()
            #expect(model.selection == .dictation("old"), "The only one opens at once")
            actions.failure = "Still offline."
            await model.retry(model.attention[0])
            #expect(actions.retried == ["old"] && model.outcome?.text == "Still offline." && model.retryingIDs.isEmpty)

            try add(database, "older", "", audio: "older.wav", ago: 9900, state: .insertionUncertain)
            model.reload()
            model.showAttention()
            #expect(model.rows.map(\.id) == [.dictation("old"), .dictation("older")] && model.selection == nil)
            model.filter = .notes
            #expect(!model.showsAttention && model.rows.isEmpty)
        }
    }

    @Test func aMeetingStillBeingRecordedCannotBeDeleted() async throws {
        try await withModel { model, _, _ in
            let meeting = MeetingRecord(title: "Club")
            try await model.archive.save(meeting)
            await model.reloadMeetings()
            model.delete(.meeting(model.meetings[0]))
            #expect(model.pendingDelete == nil && model.rows.count == 1)
            model.beforeMeetingDelete = { _ in throw CocoaError(.userCancelled) }
            await #expect(throws: CocoaError.self) { try await model.deleteMeeting(meeting.id) }
            #expect(model.meetings.count == 1)
            model.beforeMeetingDelete = { _ in }
            model.open(.meeting(meeting.id))
            try await model.deleteMeeting(meeting.id)
            #expect(model.rows.isEmpty && model.selection == nil)
        }
    }

    @Test func aLinkShowsOneKindFromTheTop() async throws {
        try await withModel { model, database, _ in
            try add(database, "d")
            model.reload()
            model.query = "nothing"
            model.open(.dictation("d"))
            model.show(.meetings)
            #expect(model.query.isEmpty && model.filter == .meetings && model.page == nil && model.rows.isEmpty)
            model.ask()
            #expect(model.page == .ask)
            model.open(.dictation("d"))
            #expect(!model.asking)
        }
    }

    // MARK: Places

    @Test func eachPlaceKeepsWhatWasOpenSearchedAndHalfTyped() async throws {
        try await withModel { model, database, _ in
            try add(database, "d", "The porch needs paint")
            try add(database, "x", "Something else")
            try database.upsertNote(QuickNote(id: "n", title: "Lamps", body: "Two warm ones"))
            model.reload()
            model.enter(.dictations)
            model.query = "porch"
            try await until { !model.isSearching && model.rows.count == 1 }
            model.startTeaching(model.history.first { $0.id == "d" }!)
            model.teaching?.heard = "portch"

            model.enter(.notes)
            #expect(model.query.isEmpty && model.page == nil && model.teaching == nil && model.rows.map(\.id) == [.note("n")])
            // The place that was left still lists and says the same.
            #expect(model.rows(in: .dictations).map(\.id) == [.dictation("d")] && model.query(in: .dictations) == "porch")
            #expect(model.isOpen(in: .dictations) && !model.isOpen(in: .notes))
            model.open(.note("n"))
            var draft = model.draft(of: model.notes[0])
            draft.edited.body = "Three warm ones"
            model.editNote(draft)

            model.enter(.dictations)
            #expect(model.query == "porch" && model.selection == .dictation("d") && model.teaching?.heard == "portch")
            try await until { !model.isSearching }
            #expect(model.rows.map(\.id) == [.dictation("d")])
            model.enter(.notes)
            #expect(model.selection == .note("n") && model.draft(of: model.notes[0]).edited.body == "Three warm ones")
        }
    }

    @Test func aBlankNoteWaitsWhileThePersonLooksElsewhere() async throws {
        try await withModel { model, _, _ in
            model.enter(.notes)
            model.newNote()
            let id = model.selection
            model.enter(.dictations)
            model.enter(.notes)
            #expect(id != nil && model.selection == id && model.opened != nil)
        }
    }

    @Test func aDictationSavedAsANoteOpensWithTheNotes() async throws {
        try await withModel { model, database, _ in
            try add(database, "d")
            model.reload()
            model.enter(.dictations)
            model.open(.dictation("d"))
            model.saveAsNote(model.history[0])
            let note = try #require(model.selection)
            #expect(note.kind == .notes)
            model.enter(note.kind)
            #expect(model.selection == note && model.outcome?.recordID == note && model.filter == .notes)
            model.enter(.dictations)
            #expect(model.selection == nil && model.outcome == nil)
        }
    }

    @Test func meetingsKeepTheirQuestionAndADeleteLeavesEveryPlace() async throws {
        try await withModel { model, database, _ in
            try add(database, "d")
            model.reload()
            model.enter(.meetings)
            model.ask()
            model.enter(.dictations)
            #expect(!model.asking && model.page == nil && model.isOpen(in: .meetings))
            model.delete(.dictation(model.history[0]))
            model.enter(.meetings)
            #expect(model.page == .ask && model.rows(in: .dictations).isEmpty)
            model.undoDelete()
            #expect(model.rows(in: .dictations).count == 1)
        }
    }

    @Test func recordingsThatWaitAreListedInTheirPlace() async throws {
        try await withModel { model, database, _ in
            for id in ["a", "b"] { try add(database, id, "", audio: "\(id).wav", state: .failedRetryable) }
            try add(database, "d")
            model.reload()
            model.enter(.dictations)
            model.showAttention(in: .dictations)
            #expect(model.filter == .dictations && model.rows.count == 2)
            model.enter(.notes)
            model.enter(.dictations)
            #expect(model.showsAttention && model.rows.count == 2)
            // They were dealt with while the person was elsewhere, so the whole list comes back.
            model.enter(.notes)
            for id in ["a", "b"] { try add(database, id, "Now it has words") }
            model.reload()
            #expect(model.rows(in: .dictations).count == 3)
            model.enter(.dictations)
            #expect(!model.showsAttention && model.rows.count == 3)
        }
    }

    @Test func aLateResultWaitsWithItsRecord() async throws {
        try await withModel { model, database, actions in
            try add(database, "d", "", audio: "d.wav", state: .failedRetryable)
            model.reload()
            model.enter(.dictations)
            model.open(.dictation("d"))
            actions.failure = "The service did not answer."
            actions.duringRetry = { model.enter(.notes) }
            await model.retry(model.history[0])
            #expect(model.outcome == nil)
            model.enter(.dictations)
            #expect(model.outcome?.recordID == .dictation("d") && model.outcome?.isProblem == true)
        }
    }

    @Test func aCopyOfANoteChangedElsewhereIsOpenWhenThePersonReturns() async throws {
        try await withModel { model, database, _ in
            let note = QuickNote(id: "n", title: "Lamps", body: "Two")
            try database.upsertNote(note)
            model.reload()
            model.enter(.notes)
            model.open(.note("n"))
            var draft = model.draft(of: model.notes[0])
            draft.edited.body = "Three"
            model.editNote(draft)
            model.enter(.dictations)
            try database.upsertNote(QuickNote(id: "n", title: "Lamps", body: "Four", updatedAt: Date().addingTimeInterval(60)))
            model.saveEverything()
            #expect(Set(database.listNotes().map(\.body)) == ["Three", "Four"])
            model.enter(.notes)
            guard case .note(let open)? = model.opened else { Issue.record("The copy is open"); return }
            #expect(open.body == "Three")
        }
    }

    @Test func dictatedWordsGoBelowWhatANoteSaysWhileItIsEdited() async throws {
        try await withModel { model, database, _ in
            try database.upsertNote(QuickNote(id: "n", title: "Lamps", body: "Two"))
            model.reload()
            var draft = model.draft(of: model.notes[0])
            draft.edited.body = "Two warm ones"
            model.editNote(draft)
            #expect(model.append("And a timer.", toNote: "n") == .added)
            #expect(database.listNotes().map(\.body) == ["Two warm ones\nAnd a timer."])
            model.newNote()
            guard case .note(let blank)? = model.selection else { return #expect(Bool(false), "A new note is open") }
            #expect(model.append("First words.", toNote: blank) == .added)
            #expect(database.listNotes().first { $0.id == blank }?.body == "First words.")
            model.delete(.note(model.notes.first { $0.id == "n" }!))
            #expect(model.append("Too late", toNote: "n") == .newNote)
            // A new note that was left while its first words were still being transcribed.
            model.newNote()
            guard case .note(let left)? = model.selection else { return #expect(Bool(false), "A new note is open") }
            model.close()
            #expect(model.append("Late words", toNote: left) == .newNote)
            #expect(Set(database.listNotes().map(\.body)).isSuperset(of: ["Too late", "Late words"]))
        }
    }

    @Test func aListIsSplitByDayWithPinnedNotesFirst() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 0, minute: 30)))
        func note(_ id: String, ago hours: Double, pinned: Bool = false) -> FlowRecord {
            .note(QuickNote(id: id, title: id, body: "", pinned: pinned, updatedAt: now.addingTimeInterval(-hours * 3600)))
        }
        let rows = [note("p", ago: 90, pinned: true), note("a", ago: 0.2), note("b", ago: 1), note("c", ago: 50), note("d", ago: 24 * 400)]
        let days = RecordList.byDay(rows, now: now, calendar: calendar)
        #expect(days.map(\.title) == ["Pinned", "Today", "Yesterday", "Monday, December 21", "November 19, 2025"])
        #expect(days.flatMap(\.records) == rows)
    }

    // MARK: Deletes and transcriptions that cross

    private func pipelineNote(_ database: FlowDatabase, _ id: String, _ words: String) throws {
        var item = try #require(database.historyItem(id: id))
        item.state = .savedToNotes
        item.deliveredText = words
        item.updatedAt = Date()
        try database.savePipelineHistory(item, note: QuickNote(id: id, title: words, body: words))
    }

    @Test func wordsThatArriveAfterADeleteNeverBecomeANote() async throws {
        try await withModel { model, database, _ in
            try add(database, "v", "", audio: "v.wav", state: .transcribing)
            model.reload()
            model.delete(.dictation(model.history[0]))
            try pipelineNote(database, "v", "Buy lamps")
            #expect(database.listNotes().isEmpty, "Held while the delete waits")
            model.commitDelete()
            #expect(database.listNotes(includeDeleted: true).isEmpty && database.listHistory().isEmpty)
            #expect(database.historyItem(id: "v")?.deliveredText == "")
        }
    }

    @Test func undoShowsTheNoteThatFinishedInTheMeantime() async throws {
        try await withModel { model, database, _ in
            try add(database, "v", "", audio: "v.wav", state: .transcribing)
            model.reload()
            model.delete(.dictation(model.history[0]))
            try pipelineNote(database, "v", "Buy lamps")
            model.undoDelete()
            #expect(model.notes.map(\.body) == ["Buy lamps"] && model.history.map(\.id) == ["v"])
            #expect(database.pendingDeleteIDs().isEmpty)
        }
    }

    @Test func aDeletedRecordingIsNotSentAgain() async throws {
        try await withModel { model, database, actions in
            try add(database, "f", "", audio: "f.wav", state: .failedRetryable)
            model.reload()
            let item = model.history[0]
            #expect(model.attention.count == 1 && model.waitingCount() == 1 && database.listRetryableHistory().count == 1)
            model.delete(.dictation(item))
            #expect(model.attention.isEmpty && model.waitingCount() == 0 && database.listRetryableHistory().isEmpty)
            #expect(throws: CancellationError.self) { try database.claimRecording(item) }
            await model.retry(item)
            #expect(actions.retried.isEmpty)
            model.showAttention()
            #expect(model.selection == nil && !model.showsAttention)
            model.undoDelete()
            #expect(model.attention.count == 1 && model.waitingCount() == 1)
        }
    }

    @Test func aDeleteCutOffByTheAppEndingBringsTheRecordBackWhole() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-cut-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try FlowDatabase(rootDirectory: root)
        try add(database, "v", "", audio: "v.wav", state: .transcribing)
        func launch() -> RecordsModel {
            RecordsModel(coordinator: DictationCoordinator(database: database, vault: KeychainVault(readOnly: CloudConfig())),
                         archive: MeetingArchive(directory: root, profileID: UUID()), undoTime: .seconds(600))
        }
        let first = launch()
        first.reload()
        first.delete(.dictation(first.history[0]))
        try pipelineNote(database, "v", "Buy lamps")
        // The app ends here. The next launch finds the mark.
        let second = launch()
        second.reload()
        #expect(second.history.first?.audioRelPath == "v.wav" && second.notes.map(\.body) == ["Buy lamps"])
        #expect(database.pendingDeleteIDs().isEmpty)
    }

    @Test func aRetryThatEndsBecauseOfTheDeleteSaysNothing() async throws {
        try await withModel { model, database, actions in
            try add(database, "f", "", audio: "f.wav", state: .failedRetryable)
            model.reload()
            let item = model.history[0]
            actions.failure = "Cancelled."
            actions.duringRetry = {
                model.delete(.dictation(item))
                model.commitDelete()
            }
            await model.retry(item)
            #expect(model.problem == nil && model.outcome == nil)
        }
    }

    @Test func deletingWhileTypingKeepsANewerVersionThatWasNotRead() async throws {
        try await withModel { model, database, _ in
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "One"))
            model.reload()
            model.open(.note("n"))
            var draft = model.draft(of: model.notes[0])
            draft.edited.body = "Mine"
            model.editNote(draft)
            // Synced by the keyboard, so the app has not read it yet.
            try database.upsertNote(QuickNote(id: "n", title: "Plan", body: "Theirs", updatedAt: Date().addingTimeInterval(60)))
            model.delete(.note(model.notes[0]))
            #expect(model.pendingDelete == nil && model.conflictedNoteID == "n" && model.selection == .note("n"))
            #expect(database.listNotes().map(\.body) == ["Theirs"], "Nothing deleted and no copy made")
        }
    }

    // MARK: Library

    @Test func snippetsAndWordsComeBackWithUndo() async throws {
        try await withModel { model, database, _ in
            try database.upsertSnippet(SnippetEntry(id: "s", trigger: "sig", expansion: "Kind regards"))
            try database.saveLibraryWord("Wrenfield")
            let snippet = try #require(database.listSnippets().first), word = try #require(database.listVocabulary().first)
            model.delete(snippet)
            #expect(model.isLeaving(snippet) && !model.isLeaving(word) && database.listSnippets().count == 1)
            model.undoDelete()
            #expect(!model.isLeaving(snippet))
            model.remove(word)
            #expect(model.isLeaving(word))
            // A second delete carries out the first.
            model.delete(snippet)
            #expect(database.listVocabulary().isEmpty && database.listSnippets().count == 1)
            model.commitDelete()
            #expect(database.listSnippets().isEmpty && database.listSnippets(includeDeleted: true).first?.deletedAt != nil)
        }
    }

    @Test func aSnippetChangedElsewhereIsNotDeleted() async throws {
        try await withModel { model, database, _ in
            try database.upsertSnippet(SnippetEntry(id: "s", trigger: "sig", expansion: "Kind regards"))
            let shown = try #require(database.listSnippets().first)
            model.delete(shown)
            try database.upsertSnippet(SnippetEntry(id: "s", trigger: "sig", expansion: "Best wishes", updatedAt: Date().addingTimeInterval(60)))
            model.commitDelete()
            #expect(database.listSnippets().map(\.expansion) == ["Best wishes"] && model.problem != nil)
        }
    }

    @Test func aWordAddedAgainDuringUndoIsKeptAndShown() async throws {
        try await withModel { model, database, _ in
            try database.saveLibraryWord("Wrenfeild", replacing: "ren field")
            model.remove(try #require(database.listVocabulary().first))
            var teaching = RecordsModel.Teaching(itemID: "d")
            (teaching.heard, teaching.correct) = ("ren field", "Wrenfield")
            model.teaching = teaching
            model.saveTeaching()
            let words = database.listVocabulary()
            #expect(words.map(\.correct) == ["Wrenfield"] && !words.contains(where: model.isLeaving))
            model.commitDelete()
            #expect(database.listVocabulary().map(\.correct) == ["Wrenfield"] && model.problem == nil)

            // Saved by the keyboard instead, which does not know what waits here.
            model.remove(try #require(database.listVocabulary().first))
            try database.saveLibraryWord("Wrenfields", replacing: "ren field")
            model.commitDelete()
            #expect(database.listVocabulary().map(\.correct) == ["Wrenfields"])
        }
    }

    @Test func aTriggerUsedAgainDuringUndoStaysUnique() async throws {
        try await withModel { model, database, _ in
            try database.upsertSnippet(SnippetEntry(id: "s", trigger: "sig", expansion: "Kind regards"))
            model.delete(try #require(database.listSnippets().first))
            let new = SnippetDraft(SnippetEntry(trigger: "sig", expansion: "Many thanks"), isNew: true)
            #expect(model.save(new) == .saved)
            model.undoDelete()
            #expect(database.listSnippets().map(\.expansion) == ["Many thanks"])
        }
    }

    @Test func aSnippetEditIsComparedWithWhatIsStored() async throws {
        try await withModel { model, database, _ in
            try database.upsertSnippet(SnippetEntry(id: "s", trigger: "sig", expansion: "Kind regards"))
            var draft = SnippetDraft(try #require(database.listSnippets().first))
            draft.edited.expansion = "Many thanks"
            // Written by a sync that no list has read yet.
            try database.upsertSnippet(SnippetEntry(id: "s", trigger: "sig", expansion: "Best wishes"))
            #expect(model.save(draft) == .conflict && database.listSnippets().map(\.expansion) == ["Best wishes"])
            #expect(model.save(draft, overriding: true) == .saved && database.listSnippets().map(\.expansion) == ["Many thanks"])

            // Deleted on another device: it comes back only when the person says so.
            let current = try #require(database.listSnippets().first)
            draft = SnippetDraft(current)
            draft.edited.expansion = "Thank you"
            #expect(try database.deleteSnippet(ifUnchanged: current))
            #expect(model.save(draft) == .conflict && database.listSnippets().isEmpty)
            #expect(model.save(draft, overriding: true) == .saved && database.listSnippets().map(\.expansion) == ["Thank you"])
        }
    }

    @Test func undoBringsBackASnippetEditToo() async throws {
        try await withModel { model, database, _ in
            try database.upsertSnippet(SnippetEntry(id: "s", trigger: "sig", expansion: "Kind regards"))
            let shown = try #require(database.listSnippets().first)
            var draft = SnippetDraft(shown)
            draft.edited.expansion = "Many thanks"
            model.snippetDrafts["s"] = draft
            model.delete(shown)
            model.undoDelete()
            #expect(model.snippetDrafts["s"] == draft)
            model.delete(shown)
            model.commitDelete()
            #expect(model.snippetDrafts.isEmpty && database.listSnippets().isEmpty)
        }
    }

    @Test func aFailedUndoOrDeleteDoesNotBlockTheRecording() async throws {
        try await withModel { model, database, _ in
            var handle: OpaquePointer?
            try #require(sqlite3_open(database.databaseURL.path, &handle) == SQLITE_OK)
            defer { sqlite3_close(handle) }
            let block = "CREATE TRIGGER block BEFORE DELETE ON pending_deletes BEGIN SELECT RAISE(ABORT, 'full'); END"
            try add(database, "f", "", audio: "f.wav", state: .failedRetryable)
            for finish in [model.undoDelete, model.commitDelete] {
                model.reload()
                model.delete(.dictation(try #require(model.history.first)))
                try #require(sqlite3_exec(handle, block, nil, nil, nil) == SQLITE_OK)
                finish()
                #expect(model.problem != nil && model.history.count == 1 && database.pendingDeleteIDs() == ["f"])
                try #require(sqlite3_exec(handle, "DROP TRIGGER block", nil, nil, nil) == SQLITE_OK)
                model.reload()
                #expect(database.pendingDeleteIDs().isEmpty && model.attention.count == 1)
                #expect(database.listRetryableHistory().count == 1)
            }
        }
    }

    // MARK: Meetings and AI

    private func meeting(_ title: String, _ words: String) -> MeetingRecord {
        MeetingRecord(title: title, segments: [MeetingSegment(start: 0, end: 5, text: words)])
    }

    @Test func anAnswerLeavesWithTheMeetingItQuotes() async throws {
        try await withModel { model, _, _ in
            let garden = meeting("Garden", "We plant hydrangeas by the wall."), porch = meeting("Porch", "Paint the boards.")
            for record in [garden, porch] { try await model.archive.save(record) }
            await model.reloadMeetings()
            model.question.text = "hydrangeas"
            model.answerHere()
            #expect(model.question.answer?.text.contains("hydrangeas") == true)
            try await model.deleteMeeting(porch.id)
            #expect(model.question.answer != nil, "It quotes the other meeting")
            try await model.deleteMeeting(garden.id)
            #expect(model.question.answer == nil)

            // One still on its way is dropped too, and a second is not sent meanwhile.
            let shed = meeting("Shed", "Fix the shed roof.")
            try await model.archive.save(shed)
            await model.reloadMeetings()
            model.question.text = "roof"
            await model.ask { _, records in
                #expect(records.map(\.id) == [shed.id])
                try await model.deleteMeeting(shed.id)
                return MeetingAnswer(text: "Fix the shed roof.", evidence: [], usedProvider: true)
            }
            #expect(model.question.answer == nil && !model.question.isAsking && model.question.problem != nil)

            // A meeting that was not sent can go, before and after the answer comes.
            let fence = meeting("Fence", "Mend the fence."), gate = meeting("Gate", "Oil the hinges."), wall = meeting("Wall", "Clean the bricks.")
            for record in [fence, gate, wall] { try await model.archive.save(record) }
            await model.reloadMeetings()
            model.question.text = "fence"
            await model.ask { _, _ in
                try await model.deleteMeeting(gate.id)
                return MeetingAnswer(text: "Mend it.", evidence: [], usedProvider: true)
            }
            #expect(model.question.answer != nil)
            try await model.deleteMeeting(wall.id)
            #expect(model.question.answer != nil)
            try await model.deleteMeeting(fence.id)
            #expect(model.question.answer == nil)
        }
    }

    @Test func aPaidSummaryIsAskedForOnceAndItsEndIsKept() async throws {
        try await withModel { model, _, _ in
            let garden = meeting("Garden", "We plant hydrangeas.")
            try await model.archive.save(garden)
            await model.reloadMeetings()
            var asked = 0
            await model.summarize(garden) { record in
                await MainActor.run { asked += 1 }
                let isRunning = await model.summarizing.contains(record.id)
                #expect(isRunning)
                await model.summarize(record) { _ in
                    await MainActor.run { asked += 1 }
                    throw CancellationError()
                }
                throw CloudError(code: "x", message: "No answer.", retryable: true)
            }
            #expect(asked == 1 && model.summarizing.isEmpty && model.summaryProblems[garden.id] == "No answer.")
            await model.summarize(garden) { MeetingIntelligence.summarize($0) }
            #expect(model.summaries[garden.id] != nil && model.summaryProblems.isEmpty)
        }
    }

    @Test func retryShowsWhatHappenedToTheStyle() async throws {
        try await withModel { model, database, actions in
            try add(database, "r", "", audio: "r.wav", state: .failedRetryable)
            model.reload()
            actions.notice = "Kept your words. Professional changed a number."
            await model.retry(try #require(model.history.first))
            #expect(model.outcome?.text == actions.notice)
        }
    }
}
