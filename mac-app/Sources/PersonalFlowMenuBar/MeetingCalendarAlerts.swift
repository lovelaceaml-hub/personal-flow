import SwiftUI
@preconcurrency import EventKit
@preconcurrency import UserNotifications
import PersonalFlowCore
import PersonalFlowContracts

/// Reads only the next fifteen minutes while explicitly enabled and the app is running.
@MainActor
final class MeetingCalendarAlerts: ObservableObject {
    struct Upcoming: Identifiable {
        let id: String
        let title: String
        let start: Date
    }

    static let shared = MeetingCalendarAlerts()
    @Published private(set) var enabled: Bool
    @Published private(set) var upcoming: [Upcoming] = []
    @Published private(set) var message = ""
    private let store = EKEventStore()
    private let defaults = UserDefaults.standard
    private let policy = MeetingAlertPolicy()
    private let enabledKey = "flow.meetingAlerts.enabled"
    private let notifiedKey = "flow.meetingAlerts.notified"
    private var polling: Task<Void, Never>?
    private var refreshing = false

    private init() {
        enabled = UserDefaults.standard.bool(forKey: "flow.meetingAlerts.enabled")
    }

    func start() {
        guard enabled, polling == nil else { return }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                // Wake at the next notice deadline, while checking for changes at least once per minute.
                let now = Date()
                let deadlines = self.upcoming.map { $0.start.addingTimeInterval(-self.policy.noticeLead).timeIntervalSince(now) }
                let delay = min(60, max(0.1, deadlines.filter { $0 > 0 }.min() ?? 60))
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            }
        }
    }

    func enable() async {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            message = "Enable Calendar access first."
            return
        }
        do {
            guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) else {
                message = "Notifications are denied. Change permission in System Settings."
                return
            }
            enabled = true
            defaults.set(true, forKey: enabledKey)
            message = ""
            start()
        } catch { message = "Notification permission could not be requested." }
    }

    func disable() {
        enabled = false
        defaults.set(false, forKey: enabledKey)
        polling?.cancel()
        polling = nil
        upcoming = []
        message = ""
        // Notices are submitted immediately. Remove any delivered notifications from this feature.
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: Array(notified().keys))
    }

    private func notified() -> [String: Double] {
        defaults.dictionary(forKey: notifiedKey) as? [String: Double] ?? [:]
    }

    func refresh() async {
        guard enabled else { upcoming = []; return }
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            disable()
            message = "Calendar access is no longer available."
            return
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        guard enabled, !Task.isCancelled else { return }
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            disable()
            message = "Notification permission is no longer available."
            return
        }
        let now = Date()
        let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(policy.lookAhead), calendars: nil)
        let items = store.events(matching: predicate).compactMap { event -> Upcoming? in
            guard let id = event.eventIdentifier, let start = event.startDate,
                  !event.isAllDay, policy.isUpcoming(start: start, now: now) else { return nil }
            return Upcoming(id: policy.occurrenceKey(eventID: id, start: start),
                            title: event.title ?? "Untitled meeting", start: start)
        }.sorted { $0.start < $1.start }
        upcoming = items
        var sent = notified().filter { now.timeIntervalSince1970 - $0.value < 48 * 3600 }
        for item in items where policy.shouldNotify(start: item.start, now: now, notified: sent[item.id] != nil) {
            guard enabled, !Task.isCancelled else { return }
            let content = UNMutableNotificationContent()
            content.title = "Upcoming meeting"
            content.body = item.title
            content.sound = .default
            do {
                try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: item.id, content: content, trigger: nil))
                guard enabled, !Task.isCancelled else {
                    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [item.id])
                    return
                }
                sent[item.id] = now.timeIntervalSince1970
                defaults.set(sent, forKey: notifiedKey)
            } catch { message = "A meeting notice could not be delivered." }
        }
    }
}

/// Opening Meetings only suggests a title. Recording still requires a separate action.
struct UpcomingMeetingRow: View {
    @ObservedObject private var alerts = MeetingCalendarAlerts.shared
    let onOpenMeetings: (String) -> Void

    var body: some View {
        if alerts.enabled, let item = alerts.upcoming.first {
            HStack {
                Image(systemName: "calendar")
                VStack(alignment: .leading) {
                    Text(item.title).lineLimit(2)
                    Text(item.start, style: .time).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open Meetings") { onOpenMeetings(item.title) }
            }
        }
    }
}
