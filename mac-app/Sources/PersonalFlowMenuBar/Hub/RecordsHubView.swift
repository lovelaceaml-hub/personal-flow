import PersonalFlowContracts
import SwiftUI

/// Notes, dictations and meetings in one list with one search, and the open item beside it.
/// The sidebar chooses the kind. The list, the open item and its actions are the same ones the iPhone uses.
struct RecordsHubView: View {
    @Bindable var model: HubModel
    @Bindable var records: RecordsModel
    @State private var meetingToDelete: MeetingListing?

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                header
                list
            }
            .frame(minWidth: 260, idealWidth: 300, maxWidth: 380)
            RecordDetailView(model: records, page: records.page, config: model.config)
                .frame(minWidth: 300, maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { await records.reloadMeetings() }
        .confirmationDialog("Delete this meeting?", isPresented: Binding(
            get: { meetingToDelete != nil }, set: { if !$0 { meetingToDelete = nil } }
        ), titleVisibility: .visible, presenting: meetingToDelete) { meeting in
            Button("Delete meeting", role: .destructive) {
                Task {
                    do { try await records.deleteMeeting(meeting.id) } catch { records.problem = error.localizedDescription }
                }
            }
        } message: { _ in
            Text("The meeting and its transcript will be permanently removed.")
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                Text(records.filter == .all ? "Records" : records.filter.rawValue)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Menu {
                    Button("New Note", systemImage: "square.and.pencil") { records.newNote() }
                    Button("Record Meeting", systemImage: "person.2") { model.startMeeting() }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Add")
                .help("New note or meeting")
                Button { model.onRecordQuickNote?() } label: { Image(systemName: "mic") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Record Quick Note")
                    .help("Record Quick Note")
            }
            TextField("Search", text: $records.query)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Search records")
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private var list: some View {
        // The arrow keys and VoiceOver know which record is open.
        List(selection: Binding(get: { records.selection }, set: { if let id = $0 { records.open(id) } })) {
            if records.showsAttention {
                HStack {
                    Text("Needs attention").font(.subheadline.weight(.semibold))
                    Spacer(minLength: 8)
                    Button("Show all") { records.showEverything() }.buttonStyle(.borderless).foregroundStyle(.tint)
                }
            }
            if records.filter == .meetings, !records.meetings.isEmpty {
                Button { records.ask() } label: {
                    Label("Ask about meetings", systemImage: "text.magnifyingglass")
                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .selectedRow(records.asking)
            }
            ForEach(records.rows) { record in
                RecordRow(record, showsCopy: false, isRetrying: isRetrying(record), open: { records.open(record.id) },
                          copy: model.copyText, retry: { item in Task { await records.retry(item) } }) {
                    RecordMenu(model: records, record: record, delete: delete)
                }
                .tag(record.id)
            }
            if records.hasMore, records.query.isEmpty, !records.showsAttention, records.filter == .all || records.filter == .dictations {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
                    .onAppear { records.loadMore() }
                    .id(records.history.count) // A new one each time, so it loads again when it is reached again.
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay { if records.rows.isEmpty { empty } }
    }

    @ViewBuilder private var empty: some View {
        if !records.query.isEmpty {
            if !records.isSearching { ContentUnavailableView.search(text: records.query) }
        } else {
            switch records.filter {
            case .all, .dictations:
                ContentUnavailableView("Nothing dictated yet", systemImage: "waveform",
                                       description: Text("Hold \(model.bindings.dictate.displayName) anywhere to dictate, or record a Quick Note."))
            case .notes:
                ContentUnavailableView("No notes yet", systemImage: "note.text", description: Text("Record a Quick Note, or click + to write one."))
            case .meetings:
                if let failure = records.meetingsProblem {
                    ContentUnavailableView("Meetings could not be read", systemImage: "exclamationmark.triangle", description: Text(failure))
                } else if records.meetingsLoaded {
                    ContentUnavailableView {
                        Label("No meetings yet", systemImage: "person.2")
                    } actions: {
                        Button("Record Meeting") { model.startMeeting() }.flowProminent()
                    }
                } else {
                    ProgressView()
                }
            }
        }
    }

    private func isRetrying(_ record: FlowRecord) -> Bool {
        if case .dictation(let item) = record { records.retryingIDs.contains(item.id) } else { false }
    }

    private func delete(_ record: FlowRecord) {
        if case .meeting(let meeting) = record { meetingToDelete = meeting } else { records.delete(record) }
    }
}
