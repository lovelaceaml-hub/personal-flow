import EventKit
import Foundation
import Observation

/// An event from the calendar on this iPhone, only as long as it is on screen. It is never saved or sent.
struct CalendarEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
}

/// Where events come from. Tests and samples bring their own.
@MainActor
protocol CalendarSource: AnyObject {
    var status: EKAuthorizationStatus { get }
    /// Shows the system's question, the first time.
    func requestAccess() async -> Bool
    func events(from start: Date, to end: Date) -> [CalendarEvent]
}

/// Reads the calendar and never writes to it.
@MainActor
final class SystemCalendar: CalendarSource {
    /// Made on first use, so an app that never connects never touches the calendar.
    private lazy var store = EKEventStore()

    var status: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }

    func requestAccess() async -> Bool { (try? await store.requestFullAccessToEvents()) ?? false }

    func events(from start: Date, to end: Date) -> [CalendarEvent] {
        store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .filter { event in
                let declined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
                return !event.isAllDay && event.status != .canceled && !declined
            }
            .map { event in
                let title = event.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                // Every occurrence of a repeating event has the same identifier.
                return CalendarEvent(id: "\(event.calendarItemIdentifier) \(event.startDate.timeIntervalSince1970)",
                                     title: title.isEmpty ? "Untitled event" : title, start: event.startDate, end: event.endDate)
            }
    }
}

/// What Coming up shows. Access is asked for only when the person taps Connect.
@MainActor
@Observable
final class CalendarModel {
    enum Access: Equatable { case notAsked, allowed, refused }

    /// How many events stand there before Show more.
    static let short = 3
    static let days = 14

    private(set) var access: Access
    private(set) var events: [CalendarEvent] = []
    var showsMore = false
    @ObservationIgnored private let source: any CalendarSource
    @ObservationIgnored private var changes: ObserverToken?

    init(source: any CalendarSource = SystemCalendar()) {
        self.source = source
        access = Self.access(source.status)
        changes = ObserverToken(NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })
    }

    private static func access(_ status: EKAuthorizationStatus) -> Access {
        switch status {
        case .notDetermined: .notAsked
        case .fullAccess: .allowed
        default: .refused // Also "add events only", which cannot read them.
        }
    }

    func connect() async {
        _ = await source.requestAccess()
        refresh()
    }

    /// Reads again. Access can be taken away in Settings at any time.
    func refresh(now: Date = Date(), calendar: Calendar = .current) {
        access = Self.access(source.status)
        guard access == .allowed, let end = calendar.date(byAdding: .day, value: Self.days, to: calendar.startOfDay(for: now)) else {
            events = []
            return
        }
        events = source.events(from: now, to: end).filter { $0.end > now }.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
    }

    var shown: [CalendarEvent] { showsMore ? events : Array(events.prefix(Self.short)) }
    var hasMore: Bool { events.count > Self.short }
}

/// Things of one day, for lists by day.
struct DayGroup<Item>: Identifiable {
    let day: Date
    let items: [Item]
    var id: Date { day }

    /// Groups what is already in order.
    static func groups(_ items: [Item], calendar: Calendar = .current, date: (Item) -> Date) -> [DayGroup] {
        var groups: [(Date, [Item])] = []
        for item in items {
            let day = calendar.startOfDay(for: date(item))
            if groups.last?.0 == day { groups[groups.count - 1].1.append(item) } else { groups.append((day, [item])) }
        }
        return groups.map { DayGroup(day: $0.0, items: $0.1) }
    }

    /// "Today", "Tomorrow", "Yesterday" or "Monday, Dec 21", with the year when it is another one.
    func name(now: Date = Date(), calendar: Calendar = .current) -> String {
        switch calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: day).day {
        case 0: return "Today"
        case 1: return "Tomorrow"
        case -1: return "Yesterday"
        default:
            let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide).month(.abbreviated).day()
            return day.formatted(calendar.isDate(day, equalTo: now, toGranularity: .year) ? style : style.year())
        }
    }
}
