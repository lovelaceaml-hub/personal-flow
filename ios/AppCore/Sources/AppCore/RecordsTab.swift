#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Notes, dictations and meetings in one list, with one search and a filter.
struct RecordsTab: View {
    let host: SessionHost
    @Bindable var records: RecordsModel
    @State private var recordingMeeting = false
    @State private var meetingToDelete: MeetingListing?
    @State private var problem: String?

    var body: some View {
        Panes(host: host, showsMain: Binding(
            get: { records.selection != nil || records.asking },
            set: { if !$0 { records.close() } }
        )) { arrangement in
            list(arrangement)
        } main: { arrangement in
            Lingering(value: records.page, isOn: arrangement == .single) { page in
                RecordDetailView(model: records, page: page, config: host.config)
                    // A record names itself on its page.
                    .navigationTitle(page == .ask ? "Meetings" : "")
            }
        }
        .problemAlert($problem)
        .task { await records.reloadMeetings() }
        .sheet(isPresented: $recordingMeeting, onDismiss: { reloadMeetings() }) {
            MeetingCapturePanel(host: host, archive: records.archive) { reloadMeetings() }
        }
        // A sheet would hide that the microphone is on, and how to go back.
        .onChange(of: host.isDictating) { _, dictating in if dictating { recordingMeeting = false } }
        .confirmationDialog("Delete this meeting?", isPresented: Binding(
            get: { meetingToDelete != nil }, set: { if !$0 { meetingToDelete = nil } }
        ), titleVisibility: .visible, presenting: meetingToDelete) { meeting in
            Button("Delete meeting", role: .destructive) {
                Task {
                    do { try await records.deleteMeeting(meeting.id) } catch { problem = error.localizedDescription }
                }
            }
        } message: { _ in
            Text("The meeting and its transcript will be permanently removed.")
        }
    }

    private func reloadMeetings() { Task { await records.reloadMeetings() } }

    // MARK: List

    private func list(_ arrangement: PaneArrangement) -> some View {
        // The copy button brings its own room.
        let insets = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: arrangement == .single ? 8 : 16)
        return List {
            if records.showsAttention {
                HStack {
                    Text("Needs attention").font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    Button("Show all") { records.showEverything() }.buttonStyle(.borderless).frame(minHeight: 44)
                }
                .listRowInsets(insets)
            }
            if records.filter == .meetings, !records.meetings.isEmpty {
                Button {
                    UIApplication.endTyping()
                    records.ask()
                } label: {
                    Label("Ask about meetings", systemImage: "text.magnifyingglass").frame(minHeight: 44)
                }
                .listRowInsets(insets)
                .selectedRow(records.asking && arrangement != .single)
            }
            ForEach(records.rows) { record in
                RecordRow(record, showsCopy: arrangement == .single, isRetrying: isRetrying(record),
                          open: { open(record.id) }, copy: host.copyText, retry: retry) {
                    RecordMenu(model: records, record: record, delete: delete)
                }
                .listRowInsets(insets)
                .selectedRow(records.selection == record.id && arrangement != .single)
                .swipeActions(edge: .leading) {
                    if let text = record.copyText {
                        Button("Copy", systemImage: "doc.on.doc") { host.copyText(text) }.tint(FlowTheme.swipe)
                    }
                }
                .swipeActions(edge: .trailing) {
                    // A meeting asks first, so its row must not slide away as if it were gone.
                    let asks = if case .meeting = record { true } else { false }
                    Button("Delete", systemImage: "trash", role: asks ? nil : .destructive) { delete(record) }
                        .tint(FlowTheme.deleteSwipe)
                }
            }
            if records.hasMore, records.query.isEmpty, !records.showsAttention, records.filter == .all || records.filter == .dictations {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .onAppear { records.loadMore() }
                    .id(records.history.count) // A new one each time, so it loads again when it is reached again.
            }
        }
        .paneList()
        .scrollDismissesKeyboard(.immediately)
        .overlay { if records.rows.isEmpty { empty } }
        .safeAreaBar(edge: .top) {
            ListHeader(search: $records.query) {
                Picker("Show", selection: $records.filter) {
                    ForEach(RecordFilter.allCases) { Text($0.rawValue).tag($0) }
                }
            }
        }
        .navigationTitle("Records")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Add", systemImage: "plus") {
                    Button("New Note", systemImage: "square.and.pencil") { records.newNote() }
                    Button("Record Meeting", systemImage: "person.2") { startMeeting() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Record Quick Note", systemImage: "mic") { Task { await host.startQuickNote() } }
                    .disabled(host.activity == .recording)
            }
        }
        .refreshable {
            await records.reloadMeetings()
            await host.syncNow()
        }
    }

    @ViewBuilder private var empty: some View {
        if !records.query.isEmpty {
            if !records.isSearching { ContentUnavailableView.search(text: records.query) }
        } else {
            switch records.filter {
            case .all, .dictations:
                ContentUnavailableView("Nothing dictated yet", systemImage: "waveform",
                                       description: Text("Tap the waveform on the Personal Flow keyboard, or record a Quick Note."))
            case .notes:
                ContentUnavailableView("No notes yet", systemImage: "note.text", description: Text("Record a Quick Note, or tap + to write one."))
            case .meetings:
                if let failure = records.meetingsProblem {
                    ContentUnavailableView("Meetings could not be read", systemImage: "exclamationmark.triangle", description: Text(failure))
                } else if records.meetingsLoaded {
                    ContentUnavailableView {
                        Label("No meetings yet", systemImage: "person.2")
                    } actions: {
                        Button("Record Meeting") { startMeeting() }.flowProminent()
                    }
                } else {
                    ProgressView()
                }
            }
        }
    }

    // MARK: Actions

    private func open(_ id: FlowRecord.ID) {
        UIApplication.endTyping()
        records.open(id)
    }

    private func isRetrying(_ record: FlowRecord) -> Bool {
        if case .dictation(let item) = record { records.retryingIDs.contains(item.id) } else { false }
    }

    private func retry(_ item: HistoryItem) { Task { await records.retry(item) } }

    private func delete(_ record: FlowRecord) {
        if case .meeting(let meeting) = record { meetingToDelete = meeting } else { records.delete(record) }
    }

    private func startMeeting() {
        switch host.activity {
        case .idle: recordingMeeting = true
        case .recording where host.isDictating: problem = "Finish your dictation first. Then you can record a meeting."
        case .recording: problem = "Finish your note first. Then you can record a meeting."
        case .processing: problem = "Your last note is still being transcribed. Try again in a moment."
        }
    }
}
#endif
