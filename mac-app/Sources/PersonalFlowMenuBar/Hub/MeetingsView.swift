import SwiftUI
import PersonalFlowContracts
import PersonalFlowCore

struct MeetingsView: View {
    let archive: MeetingArchive
    let config: CloudConfig
    @ObservedObject var capture: MeetingCaptureService
    @Binding var proposedTitle: String
    @State private var showCapture = false
    @State private var revision = 0

    var body: some View {
        MeetingLibraryView(archive: archive, config: config, revision: revision, beforeDelete: { id in
            guard capture.canDeleteMeeting(id: id) else { throw CocoaError(.userCancelled) }
            try MeetingShareStore(profileID: MeetingArchive.defaultProfileID).revoke(id)
            capture.refreshRecovery()
            if capture.recoverableRecords.contains(where: { $0.id == id }) {
                try capture.discardRecovery(id: id)
            }
        }) {
            showCapture = true
        }
        .sheet(isPresented: $showCapture, onDismiss: { revision += 1; proposedTitle = "" }) {
            MacMeetingCapturePanel(capture: capture, title: proposedTitle)
                .interactiveDismissDisabled(capture.isRecording)
        }
        .onAppear {
            capture.refreshRecovery()
            if !proposedTitle.isEmpty { showCapture = true }
        }
    }
}

private struct MacMeetingCapturePanel: View {
    @ObservedObject var capture: MeetingCaptureService
    @Environment(\.dismiss) private var dismiss
    @State var title: String
    @State private var consent = false
    @State private var systemAudio = false
    @State private var busy = false
    @State private var confirmDiscard = false
    @State private var error: String?
    @State private var recoveryToDelete: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Record meeting").font(.title.bold())
            if capture.isRecording {
                Label(capture.isPaused ? "Paused" : "Recording", systemImage: capture.isPaused ? "pause.circle" : "record.circle")
                    .font(.headline)
                Text(String(format: "%02d:%02d", Int(capture.elapsed) / 60, Int(capture.elapsed) % 60))
                    .font(.title.monospacedDigit())
                ProgressView(value: Double(capture.level)).tint(.teal)
                    .accessibilityLabel("Microphone level")
                HStack {
                    Button(capture.isPaused ? "Resume" : "Pause") {
                        run {
                            if capture.isPaused { try await capture.resume() }
                            else { await capture.pause() }
                        }
                    }
                    Button("Stop and save") {
                        run {
                            _ = try await capture.stop()
                            // When some audio still needs a retry, stay open and say so.
                            if capture.recoverableRecords.isEmpty { dismiss() }
                        }
                    }.buttonStyle(.borderedProminent).tint(.teal)
                }
                Button("Discard recording", role: .destructive) { confirmDiscard = true }
            } else {
                startForm
                if !capture.recoverableRecords.isEmpty {
                    Divider()
                    unfinished
                }
            }
            Text(capture.status).font(.caption).foregroundStyle(.secondary)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            if busy { ProgressView() }
        }
        .padding(24)
        .frame(width: 420)
        .onAppear { capture.refreshRecovery() }
        .disabled(busy)
        .confirmationDialog("Discard this recording?", isPresented: $confirmDiscard) {
            Button("Discard recording", role: .destructive) {
                run { await capture.discard(); dismiss() }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("The recorded audio will be permanently removed.") }
        .confirmationDialog("Discard unfinished meeting?", isPresented: Binding(
            get: { recoveryToDelete != nil },
            set: { if !$0 { recoveryToDelete = nil } }
        )) {
            Button("Discard recording", role: .destructive) {
                if let id = recoveryToDelete {
                    do { try capture.discardRecovery(id: id) }
                    catch { self.error = error.localizedDescription }
                }
                recoveryToDelete = nil
            }
            Button("Cancel", role: .cancel) { recoveryToDelete = nil }
        } message: { Text("Retained audio will be permanently removed.") }
    }

    @ViewBuilder private var startForm: some View {
        TextField("Meeting title", text: $title)
        Toggle("Include system audio", isOn: $systemAudio)
        Toggle("Everyone has agreed to recording", isOn: $consent)
        Text("Tell participants what will be recorded. Audio is sent to your configured transcription provider.")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            Button("Cancel") { dismiss() }
            Spacer()
            Button("Start recording") {
                run {
                    try await capture.start(title: title.trimmingCharacters(in: .whitespacesAndNewlines), consent: consent, systemAudio: systemAudio)
                }
            }
            .buttonStyle(.borderedProminent).tint(.teal)
            .disabled(!consent || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    @ViewBuilder private var unfinished: some View {
        Text("Unfinished meetings").font(.headline)
        Text("Recover sends retained audio to your configured transcription provider.")
            .font(.caption).foregroundStyle(.secondary)
        ForEach(capture.recoverableRecords) { record in
            VStack(alignment: .leading) {
                Text(record.title).font(.headline)
                HStack {
                    Button("Recover and save") {
                        run { try await capture.retryRecovery(id: record.id); dismiss() }
                    }
                    Button("Discard", role: .destructive) { recoveryToDelete = record.id }
                }
            }
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do { try await operation(); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}
