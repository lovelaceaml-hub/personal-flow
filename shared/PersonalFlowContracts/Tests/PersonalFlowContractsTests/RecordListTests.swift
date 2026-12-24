import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Record list")
struct RecordListTests {
    private func at(_ seconds: Double) -> Date { Date(timeIntervalSince1970: seconds) }

    private func spoken(_ id: String, _ text: String, at seconds: Double, state: FlowRequestState = .delivered) -> HistoryItem {
        HistoryItem(id: id, source: .iPhoneKeyboard, state: state, rawText: text, deliveredText: text, createdAt: at(seconds))
    }

    private func meeting(_ title: String, at seconds: Double) -> MeetingListing {
        MeetingListing(MeetingRecord(title: title, startedAt: at(seconds)))
    }

    @Test func eachFilterListsItsKindAndAllListsAVoiceNoteOnce() {
        let notes = [QuickNote(id: "v", title: "Porch", body: "Two lamps", updatedAt: at(30)), QuickNote(id: "n", title: "Shelf", body: "Oak", updatedAt: at(10))]
        let dictations = [spoken("d", "Hello", at: 40), spoken("v", "Two lamps", at: 30, state: .savedToNotes)]
        let club = meeting("Club", at: 20)
        func ids(_ filter: RecordFilter) -> [FlowRecord.ID] {
            RecordList.rows(filter: filter, notes: notes, dictations: dictations, meetings: [club]).map(\.id)
        }
        #expect(ids(.all) == [.dictation("d"), .note("v"), .meeting(club.id), .note("n")])
        #expect(ids(.notes) == [.note("v"), .note("n")])
        // Its recording stays reachable, also after the note is deleted.
        #expect(ids(.dictations) == [.dictation("d"), .dictation("v")])
        #expect(ids(.meetings) == [.meeting(club.id)])
    }

    @Test func allNeverHidesAGapWhileOlderDictationsAreNotLoaded() {
        let old = QuickNote(id: "old", title: "Old", body: "", updatedAt: at(5))
        let dictations = [spoken("a", "A", at: 40), spoken("b", "B", at: 20)]
        #expect(RecordList.rows(filter: .all, notes: [old], dictations: dictations, meetings: [], complete: false).count == 2)
        #expect(RecordList.rows(filter: .all, notes: [old], dictations: dictations, meetings: []).count == 3)
        #expect(RecordList.rows(filter: .notes, notes: [old], dictations: dictations, meetings: [], complete: false).count == 1)
    }

    @Test func aSearchFindsAVoiceNoteByItsOriginalWords() {
        let note = QuickNote(id: "v", title: "Porch", body: "Two lamps", updatedAt: at(30))
        // The database found the recording. The note itself no longer has the word.
        let found = [spoken("v", "um two lanterns", at: 30, state: .savedToNotes)]
        #expect(RecordList.results(filter: .all, query: "lanterns", notes: [note], dictations: found, meetings: []).map(\.id) == [.note("v")])
        #expect(RecordList.results(filter: .all, query: "lanterns", notes: [], dictations: found, meetings: []).map(\.id) == [.dictation("v")])
        #expect(RecordList.results(filter: .notes, query: "lamps", notes: [note], dictations: [], meetings: []).map(\.id) == [.note("v")])
        #expect(RecordList.results(filter: .notes, query: "lanterns", notes: [note], dictations: found, meetings: []).isEmpty)
    }

    @Test func aRowSaysItsProblemOnlyWhenThereIsOne() {
        var item = HistoryItem(source: .iPhoneNote, state: .failedRetryable, audioRelPath: "a.wav")
        #expect(item.needsRecovery && item.needsAttention)
        #expect(item.problem == "Not transcribed yet")
        #expect(item.badge == "Not transcribed")
        item.errorCode = "unauthorized"
        item.errorMessage = "OpenAI rejected the API key"
        #expect(item.problem == "OpenAI rejected the API key")
        // Older bad-key failures were stored as cancelled, with their audio.
        item.state = .cancelled
        #expect(item.problem == "OpenAI rejected the API key")
        #expect(item.canRetry && item.needsAttention && !item.needsRecovery)
        item.errorCode = nil
        #expect(item.problem == nil, "Cancelled on purpose")
        item.state = .insertionUncertain
        #expect(item.needsRecovery && item.badge == "May not have arrived")
        item.state = .delivered
        #expect(item.problem == nil && item.badge == nil && !item.needsRecovery)
    }

    @Test func aDictationCancelledOnTheMacIsNotAProblem() {
        var item = HistoryItem(source: .macDictation, state: .cancelled, audioRelPath: "a.wav")
        item.errorCode = "cancelled"
        item.errorMessage = "Cancelled"
        #expect(item.problem == "Cancelled" && item.badge == "Cancelled")
        #expect(item.canRetry && !item.needsAttention)
    }

    @Test func wordsAsHeardStandInForMissingText() {
        var item = HistoryItem(source: .iPhoneKeyboard, rawText: "Original words")
        #expect(item.bestText == "Original words" && !item.hasOriginal)
        item.deliveredText = "Original words."
        #expect(item.bestText == "Original words." && item.hasOriginal)
    }

    @Test func aNoteWithoutATitleUsesItsFirstLineAndNeverRepeatsIt() {
        #expect(QuickNote(title: " ", body: "Call Sam\nBring keys").displayTitle == "Call Sam")
        #expect(QuickNote(title: " ", body: "Call Sam\nBring keys").displayDetail == "Bring keys")
        #expect(QuickNote(title: "Porch light", body: "Porch light. Two lamps").displayDetail == "Two lamps")
        #expect(QuickNote(title: "Plan", body: "").displayDetail == nil)
        #expect(QuickNote(title: "", body: "").displayTitle == "New note")
    }

    @Test func timesAreShort() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        calendar.locale = Locale(identifier: "en_US")
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 23, hour: 12)))
        func time(_ ago: Double) -> String { FlowWords.rowTime(now.addingTimeInterval(-ago), now: now, calendar: calendar) }
        #expect([time(5), time(300), time(3 * 3600)] == ["now", "5m", "3h"])
        #expect(time(25 * 3600) != time(24 * 3600 * 8))
        #expect(FlowWords.change(from: 100, to: 112) == "up 12%")
        #expect(FlowWords.change(from: 100, to: 91) == "down 9%")
        #expect(FlowWords.change(from: 100, to: 100) == "same")
        #expect(FlowWords.change(from: 0, to: 5) == nil)
    }

    @Test func aCursorPastShorterWordsGoesToTheirEnd() {
        let long = "Bring the seed list and two chairs 🪑", short = "Seeds 🌱"
        let end = long.endIndex..<long.endIndex
        #expect(end.fitting(short) == short.endIndex..<short.endIndex)
        #expect(end.fitting(long) == end)
        let word = long.startIndex..<long.index(long.startIndex, offsetBy: 5)
        #expect(word.fitting(short) == word && word.fitting("") == "".endIndex..<"".endIndex)
        // Inside a character of the new words.
        let inside = long.index(long.startIndex, offsetBy: 7)
        #expect((inside..<inside).fitting("Seeds 🌱") == short.endIndex..<short.endIndex)
    }

    @Test func aSnippetEditMeetsAChangeMadeMeanwhile() {
        let first = SnippetEntry(id: "s", trigger: "sig", expansion: "Kind regards")
        var draft = SnippetDraft(first)
        #expect(!draft.isChanged)
        draft.edited.expansion = "Many thanks"
        // A star tapped in the list, or another part changed on the Mac, is kept.
        var saved = first
        saved.starred = true
        saved.trigger = "bye"
        let merged = draft.merged(onto: saved)
        #expect(merged?.expansion == "Many thanks" && merged?.starred == true && merged?.trigger == "bye")
        // The same part changed in both places, so the person chooses.
        saved.expansion = "Best wishes"
        #expect(draft.merged(onto: saved) == nil)
        #expect(draft.overriding(saved).expansion == "Many thanks" && draft.overriding(saved).starred)
        // Deleted meanwhile, so the person chooses too. A new one is saved.
        #expect(draft.merged(onto: nil) == nil && draft.overriding(nil).expansion == "Many thanks")
        #expect(SnippetDraft(first, isNew: true).merged(onto: nil) == first)
    }
}
