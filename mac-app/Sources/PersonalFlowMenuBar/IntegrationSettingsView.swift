import SwiftUI
import AppKit
@preconcurrency import EventKit
import PersonalFlowCore
import PersonalFlowContracts

@MainActor
final class FlowCalendarAccess: ObservableObject {
    struct Item: Identifiable, Sendable {
        let id: String
        let title: String
        let date: Date?
    }

    @Published private(set) var events: [Item] = []
    @Published private(set) var reminders: [Item] = []
    @Published private(set) var calendarEnabled: Bool
    @Published private(set) var remindersEnabled: Bool
    @Published var message = ""
    private let store = EKEventStore()
    private let defaults: UserDefaults
    private let calendarKey: String
    private let remindersKey: String

    init(profileID: UUID, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        calendarKey = "flow.calendar.\(profileID).enabled"
        remindersKey = "flow.reminders.\(profileID).enabled"
        calendarEnabled = defaults.bool(forKey: calendarKey)
        remindersEnabled = defaults.bool(forKey: remindersKey)
    }

    func enableCalendar() async {
        do {
            guard try await store.requestFullAccessToEvents() else {
                message = "Calendar access was denied. Change it in System Settings."
                return
            }
            calendarEnabled = true
            defaults.set(true, forKey: calendarKey)
            await refresh()
        } catch { message = "Calendar access could not be requested." }
    }

    func enableReminders() async {
        do {
            guard try await store.requestFullAccessToReminders() else {
                message = "Reminders access was denied. Change it in System Settings."
                return
            }
            remindersEnabled = true
            defaults.set(true, forKey: remindersKey)
            await refresh()
        } catch { message = "Reminders access could not be requested." }
    }

    func disableCalendar() {
        calendarEnabled = false
        defaults.set(false, forKey: calendarKey)
        events = []
    }

    func disableReminders() {
        remindersEnabled = false
        defaults.set(false, forKey: remindersKey)
        reminders = []
    }

    func refresh() async {
        if calendarEnabled {
            if EKEventStore.authorizationStatus(for: .event) == .fullAccess {
                let now = Date()
                let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(7 * 86400), calendars: nil)
                events = store.events(matching: predicate).sorted { $0.startDate < $1.startDate }.map {
                    Item(id: "\($0.eventIdentifier ?? $0.title ?? "")-\($0.startDate.timeIntervalSince1970)", title: $0.title ?? "Untitled event", date: $0.startDate)
                }
            } else {
                disableCalendar()
                message = "Calendar permission is no longer available."
            }
        }
        if remindersEnabled {
            if EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
                let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
                let items: [Item] = await withCheckedContinuation { continuation in
                    store.fetchReminders(matching: predicate) { reminders in
                        let summaries = (reminders ?? []).map {
                            Item(id: $0.calendarItemIdentifier, title: $0.title ?? "Untitled reminder",
                                 date: $0.dueDateComponents.flatMap { Calendar.current.date(from: $0) })
                        }
                        continuation.resume(returning: summaries)
                    }
                }
                guard remindersEnabled, !Task.isCancelled,
                      EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { return }
                reminders = items.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
            } else {
                disableReminders()
                message = "Reminders permission is no longer available."
            }
        }
    }
}

/// Mount in the Hub settings with the current profile's meeting records.
struct IntegrationSettingsView: View {
    private struct ShareEntry: Identifiable {
        let id: UUID
        let title: String
    }
    let meetings: [MeetingRecord]
    let profileID: UUID
    @StateObject private var calendar: FlowCalendarAccess
    @State private var shared: [ShareEntry] = []
    @State private var selected: UUID?
    @State private var status = ""
    @ObservedObject private var alerts = MeetingCalendarAlerts.shared

    init(meetings: [MeetingRecord], profileID: UUID) {
        self.meetings = meetings
        self.profileID = profileID
        _calendar = StateObject(wrappedValue: FlowCalendarAccess(profileID: profileID))
    }

    private var shares: MeetingShareStore { MeetingShareStore(profileID: profileID) }

    var body: some View {
        Form {
            Section("Calendar and reminders") {
                Text("Read upcoming events and incomplete reminders from accounts already enabled in macOS. Access is optional.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text("Calendar")
                    Spacer()
                    if calendar.calendarEnabled {
                        Button("Disconnect") { alerts.disable(); calendar.disableCalendar() }
                    } else {
                        Button("Enable") { Task { await calendar.enableCalendar() } }
                    }
                }
                if calendar.calendarEnabled {
                    ForEach(calendar.events.prefix(8)) { item in
                        LabeledContent(item.title) {
                            if let date = item.date { Text(date, format: .dateTime.weekday().month().day().hour().minute()) }
                        }
                    }
                    if calendar.events.isEmpty { Text("No events in the next seven days.").foregroundStyle(.secondary) }
                }
                HStack {
                    Text("Reminders")
                    Spacer()
                    if calendar.remindersEnabled {
                        Button("Disconnect") { calendar.disableReminders() }
                    } else {
                        Button("Enable") { Task { await calendar.enableReminders() } }
                    }
                }
                if calendar.remindersEnabled {
                    ForEach(calendar.reminders.prefix(8)) { item in
                        LabeledContent(item.title) {
                            if let date = item.date { Text(date, style: .date) }
                        }
                    }
                    if calendar.reminders.isEmpty { Text("No incomplete reminders.").foregroundStyle(.secondary) }
                }
                if calendar.calendarEnabled {
                    if alerts.enabled {
                        Button("Turn off meeting reminders") { alerts.disable() }
                    } else {
                        Button("Notify before meetings") { Task { await alerts.enable() } }
                    }
                    if !alerts.message.isEmpty { Text(alerts.message).foregroundStyle(.secondary) }
                }
                Button("Refresh") { Task { await calendar.refresh(); await alerts.refresh() } }
                    .disabled(!calendar.calendarEnabled && !calendar.remindersEnabled)
                Button("Open Privacy Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") {
                        NSWorkspace.shared.open(url)
                    }
                }
                if !calendar.message.isEmpty { Text(calendar.message).foregroundStyle(.secondary) }
            }
            Section("Meeting access for MCP clients") {
                Text("All local MCP clients using this profile can read the transcripts you share here. Revoking stops new reads. Clients may keep content already received.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Meeting", selection: $selected) {
                    Text("Choose a meeting").tag(nil as UUID?)
                    ForEach(meetings, id: \.id) { meeting in
                        Text(meeting.title).tag(Optional(meeting.id))
                    }
                }
                Button("Share selected meeting") {
                    guard let meeting = meetings.first(where: { $0.id == selected }) else { return }
                    let transcript = meeting.segments.map { segment in
                        if let speaker = segment.speaker { return "\(speaker): \(segment.text)" }
                        return segment.text
                    }.joined(separator: "\n")
                    do {
                        try shares.grant(SharedMeeting(id: meeting.id, title: meeting.title,
                            startedAt: meeting.startedAt, transcript: transcript))
                        reloadShares()
                        status = "Meeting shared."
                    } catch { status = "Could not share the meeting." }
                }.disabled(selected == nil)
                ForEach(shared) { meeting in
                    HStack {
                        Text(meeting.title)
                        Spacer()
                        Button("Revoke") {
                            do {
                                try shares.revoke(meeting.id)
                                reloadShares()
                                status = "Meeting access revoked."
                            } catch { status = "Could not revoke access." }
                        }
                    }
                }
                Button("Copy MCP setup") { copySetup() }
                if !status.isEmpty { Text(status).foregroundStyle(.secondary) }
            }
        }
        .task {
            reloadShares()
            await calendar.refresh()
        }
    }

    private func reloadShares() {
        do {
            shared = try shares.sharedIDs().map { id in
                ShareEntry(id: id, title: (try? shares.read(id))?.title ?? "Unreadable shared meeting (\(id.uuidString))")
            }
        }
        catch { status = "Could not inspect shared meetings." }
    }

    private func copySetup() {
        let binary = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/PersonalFlowMCP")
        guard FileManager.default.isExecutableFile(atPath: binary.path) else {
            status = "The MCP executable is missing from this app build."
            return
        }
        let config: [String: Any] = ["mcpServers": ["personal-flow": [
            "command": binary.path, "args": [profileID.uuidString]
        ]]]
        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        status = "MCP configuration copied. Add it to your local client's MCP settings."
    }
}
