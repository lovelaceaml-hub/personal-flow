#if os(iOS) && DEBUG
import EventKit
import Foundation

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
#endif
