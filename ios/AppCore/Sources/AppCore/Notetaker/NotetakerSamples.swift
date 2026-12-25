#if os(iOS) && DEBUG
import EventKit
import Foundation
import PersonalFlowContracts

/// Made-up events for screenshots, without the system's question: `-pfCalendar sample`, `ask` or `refused`.
@MainActor
final class SampleCalendar: CalendarSource {
    static let requested: SampleCalendar? = UserDefaults.standard.string(forKey: "pfCalendar").map { SampleCalendar($0) }

    let status: EKAuthorizationStatus

    private init(_ kind: String) {
        status = switch kind {
        case "ask": .notDetermined
        case "refused": .denied
        default: .fullAccess
        }
    }

    func requestAccess() async -> Bool { false }

    func events(from start: Date, to end: Date) -> [CalendarEvent] {
        let titles: [(String, Double, Double)] = [
            ("Workshop planning", -0.2, 0.8), ("Garden committee: spring planting and the new shed", 1.5, 2.5), ("Call with the painter", 4, 4.5),
            ("Book club", 27, 28), ("Porch repair walk-through", 50, 51), ("Neighborhood meeting", 75, 77)
        ]
        return titles.map { CalendarEvent(id: $0.0, title: $0.0, start: start.addingTimeInterval($0.1 * 3_600), end: start.addingTimeInterval($0.2 * 3_600)) }
    }
}

/// Opens one page of Notetaker for a screenshot: `-pfNotetaker place`, `end` (the list scrolled down), `meeting`, `start`, `recording`,
/// `transcript`, `bar`, `keep`, `search` or `ask`. Meetings and conversations are files put there before.
@MainActor
enum SampleNotetaker {
    static var showsEnd: Bool { UserDefaults.standard.string(forKey: "pfNotetaker") == "end" }

    static func show(in notetaker: NotetakerModel) async {
        guard let page = UserDefaults.standard.string(forKey: "pfNotetaker") else { return }
        defer { SamplePage.isUp() }
        let records = notetaker.records
        await records.reloadMeetings()
        notetaker.host.go(to: .tab(.notetaker))
        switch page {
        case "meeting": if let first = records.meetings.first { records.open(.meeting(first.id)) }
        case "start": notetaker.prepare(title: "Garden committee")
        case "recording", "transcript", "bar", "keep":
            notetaker.title = "Garden committee"
            try? notetaker.capture.pretend(title: notetaker.title, seconds: page == "keep" ? 2 : 754, live: page == "transcript" ? .sample() : nil)
            notetaker.thoughts = "South side is better.\nAsk about the water line before we dig."
            if page == "transcript" { notetaker.page = .transcript }
            if page != "bar" { notetaker.sheet = .recording }
            notetaker.asksToKeep = page == "keep"
        case "search": (notetaker.searchText, notetaker.sheet) = ("porch", .search)
        case "ask":
            if let last = records.assistant.conversations.first { records.assistant.open(last) }
            notetaker.sheet = .ask
        default: break
        }
    }
}
#endif
