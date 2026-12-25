#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Meetings: what comes up, and those of the past by day.
struct NotetakerTab: View {
    @Environment(\.openURL) private var openURL
    let host: SessionHost
    @Bindable var notetaker: NotetakerModel
    @State private var deleting: MeetingListing?
    @State private var discarding: MeetingRecording?

    private var records: RecordsModel { host.records }

    var body: some View {
        Panes(host: host, showsMain: Binding(
            get: { records.isOpen(in: .meetings) }, set: { if !$0, records.filter == .meetings { records.close() } }
        )) { arrangement in
            list(arrangement)
        } main: { arrangement in
            Lingering(value: records.page(in: .meetings), isOn: arrangement == .single || records.isOpen(in: .meetings)) { page in
                if page == nil {
                    ContentUnavailableView("No meeting open", systemImage: "person.2", description: Text("Choose a meeting to read it here."))
                } else {
                    RecordDetailView(model: records, page: page, config: host.config).navigationTitle("")
                }
            }
        }
        .task {
            notetaker.calendar.refresh()
            await records.reloadMeetings()
        }
        .confirmationDialog("Delete this meeting?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { meeting in
            Button("Delete meeting", role: .destructive) {
                Task { do { try await records.deleteMeeting(meeting.id) } catch { notetaker.problem = error.localizedDescription } }
            }
        } message: { _ in Text("The meeting and its transcript will be permanently removed.") }
        .confirmationDialog("Discard this recording?", isPresented: Binding(get: { discarding != nil }, set: { if !$0 { discarding = nil } }),
                            titleVisibility: .visible, presenting: discarding) { meeting in
            Button("Discard recording", role: .destructive) { notetaker.discard(meeting) }
        } message: { _ in Text("The recorded audio will be permanently removed.") }
    }

    private func list(_ arrangement: PaneArrangement) -> some View {
        List {
            comingUp
            unfinished
            past(arrangement)
        }
        .paneList()
        .navigationTitle("Notetaker")
        .navigationBarTitleDisplayMode(.inline)
        .sideMenuButton(host)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Search", systemImage: "magnifyingglass") { notetaker.sheet = .search }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Ask AI", systemImage: "sparkles") { notetaker.sheet = .ask }
            }
        }
        // The list ends above the button, so its last row is never covered.
        .safeAreaInset(edge: .bottom, spacing: 0) { recordButton }
        #if DEBUG
        .defaultScrollAnchor(SampleNotetaker.showsEnd ? .bottom : nil)
        #endif
        .refreshable {
            notetaker.calendar.refresh()
            await records.reloadMeetings()
        }
    }

    // MARK: Coming up

    @ViewBuilder private var comingUp: some View {
        let calendar = notetaker.calendar
        switch calendar.access {
        case .notAsked:
            Section("Coming up") {
                offer("See what is next and record it with one tap. Your events stay on this iPhone.", button: "Connect calendar") {
                    Task { await calendar.connect() }
                }
            }
        case .refused:
            Section("Coming up") {
                offer("Personal Flow can’t read your calendar. You can still record. To see your events, allow full access under Calendars.",
                      button: "Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            }
        case .allowed:
            let days = DayGroup.groups(calendar.shown, date: \.start)
            if days.isEmpty {
                Section("Coming up") { Text("Nothing in the next \(CalendarModel.days) days").foregroundStyle(.secondary) }
            }
            ForEach(days) { day in
                Section {
                    ForEach(day.items) { event in EventRow(event: event) { notetaker.prepare(title: event.title) } }
                } header: {
                    if day.id == days.first?.id { comingUpHeader(day) } else { Text(day.name()) }
                }
            }
        }
    }

    private func comingUpHeader(_ day: DayGroup<CalendarEvent>) -> some View {
        let calendar = notetaker.calendar
        return HStack(alignment: .firstTextBaseline) {
            Text("Coming up · \(day.name())")
            Spacer(minLength: 8)
            if calendar.hasMore {
                Button { withAnimation { calendar.showsMore.toggle() } } label: {
                    Text(calendar.showsMore ? "Show less" : "Show more").font(.subheadline).frame(minHeight: FlowTheme.target).contentShape(Rectangle())
                }
                    .buttonStyle(.borderless)
            }
        }
    }

    private func offer(_ words: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(words).foregroundStyle(.secondary)
            Button(button, action: action).buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large)
        }
        .padding(.vertical, 4)
    }

    // MARK: Meetings

    @ViewBuilder private var unfinished: some View {
        let meetings = notetaker.capture.unfinished.filter { !notetaker.capture.isBusy($0.id) }
        if !meetings.isEmpty {
            Section {
                ForEach(meetings) { meeting in
                    UnfinishedRow(meeting: meeting, isBusy: notetaker.capture.saving != nil || notetaker.isRecording,
                                  save: { notetaker.save(meeting) }, discard: { discarding = meeting })
                }
            } header: { Text("Not saved yet") } footer: { Text("The complete recording is on this iPhone. Save sends it to your transcription service.") }
        }
    }

    @ViewBuilder private func past(_ arrangement: PaneArrangement) -> some View {
        if let failure = records.meetingsProblem {
            Section("Past") { Text("Meetings could not be read. \(failure)").foregroundStyle(FlowTheme.attention) }
        } else if records.meetingsLoaded, records.meetings.isEmpty {
            Section("Past") { Text("Your meetings appear here after you record them.").foregroundStyle(.secondary) }
        }
        ForEach(DayGroup.groups(records.meetings, date: \.startedAt)) { day in
            Section(day.name()) {
                ForEach(day.items) { meeting in
                    MeetingRow(meeting: meeting) { records.open(.meeting(meeting.id)) }
                        .selectedRow(records.selection == .meeting(meeting.id) && arrangement != .single)
                        .contextMenu { RecordMenu(model: records, record: .meeting(meeting)) { _ in deleting = meeting } }
                        .swipeActions(edge: .trailing) {
                            // It asks first, so the row must not slide away as if it were gone.
                            Button("Delete", systemImage: "trash") { deleting = meeting }.tint(FlowTheme.deleteSwipe)
                        }
                }
            }
        }
    }

    // MARK: Record

    @ViewBuilder private var recordButton: some View {
        if !notetaker.isRecording, notetaker.capture.saving == nil {
            RoundRecordButton(label: "Record meeting") { notetaker.prepare() }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct EventRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let event: CalendarEvent
    let record: () -> Void

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        Button(action: record) {
            layout {
                TimelineView(.everyMinute) { time in
                    let isNow = event.start <= time.date
                    Text(isNow ? "Now" : event.start.formatted(date: .omitted, time: .shortened))
                        .font(.subheadline.monospacedDigit().weight(isNow ? .semibold : .regular))
                        .foregroundStyle(isNow ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                }
                .frame(minWidth: 72, alignment: .leading)
                Text(event.title).lineLimit(typeSize.isAccessibilitySize ? nil : 2).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: FlowTheme.target)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Records a meeting with this title")
    }
}

private struct MeetingRow: View {
    let meeting: MeetingListing
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                Text(meeting.title).fontWeight(.medium).lineLimit(2)
                Text("\(meeting.startedAt.formatted(date: .omitted, time: .shortened)) · \(meeting.detail)")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: FlowTheme.target, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct UnfinishedRow: View {
    let meeting: MeetingRecording
    let isBusy: Bool
    let save: () -> Void
    let discard: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 2) {
                Text(meeting.journal.record.title).fontWeight(.medium).lineLimit(2)
                Text(FlowWords.moment(meeting.journal.record.startedAt)).font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: save) { Text("Save").frame(minHeight: 30) }.buttonStyle(.bordered).disabled(isBusy)
            Menu {
                Button("Discard recording", systemImage: "trash", role: .destructive, action: discard)
            } label: {
                Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("More for \(meeting.journal.record.title)")
        }
        .frame(minHeight: FlowTheme.target)
    }
}
#endif
