import EventKit
import Foundation
import Testing
@testable import AppCore

@MainActor
@Suite("Notetaker's calendar and lists")
struct NotetakerTests {
    private final class Source: CalendarSource {
        var status = EKAuthorizationStatus.notDetermined
        var answer = EKAuthorizationStatus.fullAccess
        var asked = 0
        var read = 0
        var all: [CalendarEvent] = []

        func requestAccess() async -> Bool {
            asked += 1
            status = answer
            return status == .fullAccess
        }

        func events(from start: Date, to end: Date) -> [CalendarEvent] {
            read += 1
            return all
        }
    }

    private let now = Date(timeIntervalSince1970: 1_797_500_000)

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func event(_ title: String, _ start: Double, _ hours: Double = 1) -> CalendarEvent {
        CalendarEvent(id: title, title: title, start: now.addingTimeInterval(start * 3_600), end: now.addingTimeInterval((start + hours) * 3_600))
    }

    @Test func nothingIsAskedOrReadBeforeConnect() async {
        let source = Source()
        let model = CalendarModel(source: source)
        model.refresh()
        #expect(model.access == .notAsked && source.asked == 0 && source.read == 0)
        await model.connect()
        #expect(model.access == .allowed && source.asked == 1 && source.read == 1)
    }

    @Test func refusedOrTakenAwayAccessLeavesNoEventBehind() async {
        let source = Source()
        source.all = [event("Later", 1_000_000)]
        source.answer = .denied
        let model = CalendarModel(source: source)
        await model.connect()
        #expect(model.access == .refused && model.events.isEmpty && source.read == 0)
        source.status = .fullAccess
        model.refresh()
        #expect(model.events.count == 1)
        source.status = .writeOnly
        model.refresh()
        #expect(model.access == .refused && model.events.isEmpty)
    }

    @Test func threeEventsStandThereUntilShowMore() {
        let source = Source()
        source.status = .fullAccess
        source.all = [event("Fourth", 9), event("Over", -2), event("Running", -0.5), event("Second", 2), event("Third", 3)]
        let model = CalendarModel(source: source)
        model.refresh(now: now, calendar: calendar)
        #expect(model.shown.map(\.title) == ["Running", "Second", "Third"] && model.hasMore)
        model.showsMore = true
        #expect(model.shown.map(\.title) == ["Running", "Second", "Third", "Fourth"])
    }

    @Test func daysHaveNamesAndKeepTheirOrder() {
        let dates = [0, -1, -25, -30, -24 * 400].map { now.addingTimeInterval(Double($0) * 3_600) }
        let groups = DayGroup.groups(dates, calendar: calendar) { $0 }
        #expect(groups.flatMap(\.items) == dates)
        #expect(groups[0].name(now: now, calendar: calendar) == "Today")
        #expect(groups[1].name(now: now, calendar: calendar) == "Yesterday")
        #expect(groups.last?.name(now: now, calendar: calendar).contains("2025") == true)
    }

    @Test func onlyAVeryShortRecordingAsks() {
        #expect(MeetingPolicy.asksToKeep(seconds: 5) && !MeetingPolicy.asksToKeep(seconds: 20))
    }

    @Test func aPageMakesRoomForANoteAndOnlyTheOneBeforeAMeetingComesBack() {
        for sheet in [NotetakerPages.Sheet.search, .ask] {
            var pages = NotetakerPages(open: sheet)
            pages.makeRoom(isPreparing: true)
            #expect(pages.open == nil)
            pages.comeBack()
            #expect(pages.open == nil)
        }
        var running = NotetakerPages(open: .recording)
        running.makeRoom(isPreparing: false)
        running.comeBack()
        #expect(running.open == nil, "A running meeting goes on in its bar")
        var pages = NotetakerPages(open: .recording)
        pages.makeRoom(isPreparing: true)
        #expect(pages.open == nil && pages.isSetAside)
        pages.open = .search
        pages.comeBack()
        #expect(pages.open == .search && pages.isSetAside, "What was opened since stays")
        pages.open = nil
        pages.comeBack()
        #expect(pages.open == .recording && !pages.isSetAside)
        pages.open = nil
        pages.comeBack()
        #expect(pages.open == nil, "Closed by hand it stays closed")
    }

    @Test func anotherPlaceKeepsTheTitleAndNothingOpensByItself() {
        var pages = NotetakerPages(open: .recording)
        pages.leave(isPreparing: true)
        #expect(pages.open == nil && pages.isSetAside, "The title waits for Record meeting")
        pages.comeBack()
        #expect(pages.open == nil, "A later note does not bring it back over the place")
        pages.showRecording()
        #expect(!pages.isSetAside)

        var waiting = NotetakerPages(open: .recording)
        waiting.makeRoom(isPreparing: true)
        waiting.leave(isPreparing: true)
        waiting.comeBack()
        #expect(waiting.open == .recording, "Looking around during a note changes nothing")

        for sheet in [NotetakerPages.Sheet.search, .ask] {
            var other = NotetakerPages(open: sheet)
            other.leave(isPreparing: true)
            #expect(other.open == nil && !other.isSetAside)
        }
    }

    @Test func aMeetingThatStopsIsShownInsteadOfTheSearch() {
        for (before, after) in [(NotetakerPages.Sheet.search, NotetakerPages.Sheet.recording), (.ask, .recording), (.recording, .recording)] {
            var pages = NotetakerPages(open: before)
            pages.meetingStopped()
            #expect(pages.open == after)
        }
        var none = NotetakerPages()
        none.meetingStopped()
        #expect(none.open == nil, "The bar says it")
    }

    @Test func thoughtsAndTitleSurviveACrash() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-notetaker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let meeting = try MeetingRecording(title: "Meeting", root: root)
        try meeting.write(title: " Porch ", thoughts: "Ask about lamps")
        try meeting.write(title: "", thoughts: "Ask about lamps")
        let found = try #require(MeetingRecording.unfinished(in: root).first)
        #expect(found.journal.record.title == "Porch" && found.journal.record.thoughts == "Ask about lamps")
        try found.write(title: "Porch", thoughts: "  ")
        #expect(MeetingRecording.unfinished(in: root).first?.journal.record.thoughts == nil)
    }
}
