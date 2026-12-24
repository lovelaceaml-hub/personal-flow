#if os(iOS)
import PersonalFlowContracts
import SwiftUI
import UIKit

/// Recorded meetings.
struct NotetakerTab: View {
    let host: SessionHost
    @Bindable var records: RecordsModel
    @State private var recording = false
    @State private var deleting: MeetingListing?
    @State private var problem: String?

    var body: some View {
        RecordsPlace(host: host, records: records, kind: .meetings, title: "Notetaker", delete: ask) { arrangement in
            if !records.meetings.isEmpty {
                Button {
                    UIApplication.endTyping()
                    records.ask()
                } label: {
                    Label("Ask about meetings", systemImage: "text.magnifyingglass").frame(minHeight: 44)
                }
                .selectedRow(records.asking && arrangement != .single)
            }
        } bottom: {
            RoundRecordButton(label: "Record meeting", systemImage: "record.circle", action: start).padding(.vertical, 8)
        } empty: {
            if let failure = records.meetingsProblem {
                ContentUnavailableView("Meetings could not be read", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else if records.meetingsLoaded {
                ContentUnavailableView("No meetings yet", systemImage: "person.2")
            } else {
                ProgressView()
            }
        }
        .problemAlert($problem)
        .task { await records.reloadMeetings() }
        .sheet(isPresented: $recording, onDismiss: { reload() }) {
            MeetingCapturePanel(host: host, archive: records.archive) { reload() }
        }
        .confirmationDialog("Delete this meeting?", isPresented: Binding(
            get: { deleting != nil }, set: { if !$0 { deleting = nil } }
        ), titleVisibility: .visible, presenting: deleting) { meeting in
            Button("Delete meeting", role: .destructive) {
                Task {
                    do { try await records.deleteMeeting(meeting.id) } catch { problem = error.localizedDescription }
                }
            }
        } message: { _ in
            Text("The meeting and its transcript will be permanently removed.")
        }
    }

    private func reload() { Task { await records.reloadMeetings() } }

    private func ask(_ record: FlowRecord) { if case .meeting(let meeting) = record { deleting = meeting } }

    private func start() {
        switch host.activity {
        case .idle: recording = true
        case .recording: problem = "Finish your note first. Then you can record a meeting."
        case .processing: problem = "Your last note is still being transcribed. Try again in a moment."
        }
    }
}
#endif
