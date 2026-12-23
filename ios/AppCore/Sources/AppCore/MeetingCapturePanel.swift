#if os(iOS)
import AVFoundation
import SwiftUI
import PersonalFlowContracts

@MainActor
private final class PhoneMeetingCapture: ObservableObject {
    @Published private(set) var state = MeetingPolicy.State.idle
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var level: Float = 0
    @Published private(set) var unfinished: [MeetingRecording] = []
    @Published private(set) var status = ""
    private(set) var current: MeetingRecording?
    private let recorder = DictationRecorder()
    private var meter: Task<Void, Never>?
    private var observers: [ObserverToken] = []
    private let archive: MeetingArchive
    private let coordinator: DictationCoordinator
    private let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("PersonalFlow", isDirectory: true)

    private static let partSeconds = 20.0
    private static let resumeHint = "Paused because a call or another app took the microphone. Tap Resume to continue."

    init(archive: MeetingArchive, coordinator: DictationCoordinator) {
        self.archive = archive
        self.coordinator = coordinator
        unfinished = MeetingRecording.unfinished(in: root)
        recorder.onInputChange = { [weak self] in self?.handle(.inputChanged) }
        let center = NotificationCenter.default
        observers = [
            ObserverToken(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                let options = AVAudioSession.InterruptionOptions(
                    rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
                let event: MeetingPolicy.Event = type == .began
                    ? .interrupted : .interruptionEnded(shouldResume: options.contains(.shouldResume))
                Task { @MainActor in self?.handle(event) }
            }),
            ObserverToken(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.handle(.audioReset) }
            })
        ]
    }

    private func handle(_ event: MeetingPolicy.Event) {
        switch MeetingPolicy.response(to: event, in: state) {
        case .ignore: break
        case .pause: interrupt(Self.resumeHint)
        case .resume: resumeOrExplain()
        case .restart:
            interrupt(Self.resumeHint)
            resumeOrExplain()
        case .rebuildInput:
            do { try recorder.rebuildInput() } catch { interrupt("The microphone stopped. Tap Resume to continue.") }
        }
    }

    private func resumeOrExplain() {
        do { try resume() } catch { status = Self.resumeHint }
    }

    func start(title: String) async throws {
        guard state == .idle else { throw CocoaError(.userCancelled) }
        guard await DictationRecorder.requestMicrophone() else {
            throw NSError(domain: "MeetingCapture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Personal Flow can’t use the microphone. Allow it in iPhone Settings."])
        }
        let meeting = try MeetingRecording(title: title, root: root)
        current = meeting
        elapsed = 0
        do {
            try beginPart(of: meeting)
        } catch {
            current = nil
            try? meeting.remove()
            throw error
        }
    }

    private func beginPart(of meeting: MeetingRecording) throws {
        let url = meeting.newPartURL()
        try meeting.beginPart(url, at: elapsed)
        try recorder.start(to: url, use: .meeting)
        state = .recording
        status = "Recording microphone"
        startMeter()
    }

    func resume() throws {
        guard let current, state == .paused || state == .interrupted else { return }
        try beginPart(of: current)
    }

    func pause() {
        stopPart()
        if state == .recording { state = .paused }
        status = "Paused"
    }

    private func interrupt(_ reason: String) {
        stopPart()
        state = .interrupted
        status = reason
    }

    private func stopPart() {
        meter?.cancel()
        meter = nil
        level = 0
        guard state == .recording, let current else { return }
        let audio = recorder.finish()
        // If this cannot be written down, the part is still on disk and named in the journal as open.
        try? current.finishPart(audio)
        elapsed = current.journal.activeStart
    }

    private func startMeter() {
        var stall = CaptureStall(now: ProcessInfo.processInfo.systemUptime)
        meter = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, let current else { return }
                elapsed = current.journal.activeStart + recorder.capturedSeconds
                let power = 20 * log10(max(recorder.takeLevel(), 0.000_001))
                level = max(0, min(1, (power + 60) / 60))
                if stall.isStalled(captured: elapsed, now: ProcessInfo.processInfo.systemUptime) {
                    interrupt("The microphone stopped. Tap Resume to continue.")
                } else if recorder.capturedSeconds >= Self.partSeconds {
                    let next = current.newPartURL()
                    // On failure the recorder stays in the same file, and the next tick tries again.
                    if let audio = try? recorder.rotate(to: next) { try? current.finishPart(audio, next: next) }
                }
            }
        }
    }

    /// Saves a meeting to the library and returns how many parts could not be read.
    func save(_ meeting: MeetingRecording) async throws -> Int {
        let background = BackgroundTime("Save meeting") {} // Progress is on disk after every part.
        defer { background.end() }
        if meeting === current { stopPart() }
        state = .idle
        current = nil
        defer { unfinished = MeetingRecording.unfinished(in: root) }
        status = "Transcribing saved audio"
        do {
            let unreadable = try await meeting.transcribe { try await coordinator.transcribeMeetingChunk(audioURL: $0) }
            try await archive.save(meeting.journal.record)
            try? meeting.remove()
            status = unreadable == 0 ? "Saved" : "Saved, but \(unreadable == 1 ? "1 part" : "\(unreadable) parts") could not be read. That audio was set aside on this iPhone."
            return unreadable
        } catch {
            status = "The recording is kept on this iPhone."
            throw error
        }
    }

    func discard(_ meeting: MeetingRecording) throws {
        if meeting === current {
            meter?.cancel()
            meter = nil
            recorder.cancel()
            current = nil
            state = .idle
        }
        try meeting.remove()
        unfinished = MeetingRecording.unfinished(in: root)
        status = "Discarded"
    }
}

public struct MeetingCapturePanel: View {
    @MainActor private static var activeIDs = Set<UUID>()
    @MainActor public static func canDeleteMeeting(_ id: UUID) -> Bool { !activeIDs.contains(id) }
    @StateObject private var capture: PhoneMeetingCapture
    private let host: SessionHost
    private let onChange: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var consent = false
    @State private var discarding: MeetingRecording?
    @State private var error: String?
    @State private var ownsMicrophone = false
    @State private var working = false

    public init(host: SessionHost, archive: MeetingArchive, onChange: @escaping () -> Void) {
        self.host = host
        self.onChange = onChange
        _capture = StateObject(wrappedValue: PhoneMeetingCapture(archive: archive, coordinator: host.coordinator))
    }

    public var body: some View {
        NavigationStack {
            Form {
                if let current = capture.current {
                    let recording = capture.state == .recording
                    Section("Capture") {
                        Label(recording ? "Recording" : "Paused", systemImage: recording ? "record.circle" : "pause.circle")
                            .foregroundStyle(capture.state == .interrupted ? AnyShapeStyle(FlowTheme.attention) : AnyShapeStyle(.primary))
                        Text(String(format: "%02d:%02d", Int(capture.elapsed) / 60, Int(capture.elapsed) % 60))
                            .font(.title.monospacedDigit())
                        ProgressView(value: Double(capture.level)).accessibilityLabel("Microphone level")
                        Button(recording ? "Pause" : "Resume") {
                            do {
                                if recording { capture.pause() } else { try capture.resume() }
                            } catch { self.error = error.localizedDescription }
                        }
                        Button("Stop and save") { save(current) }
                        Button("Discard recording", role: .destructive) { discarding = current }
                    }
                } else {
                    Section {
                        TextField("Meeting title", text: $title)
                        Toggle("Everyone has agreed to recording", isOn: $consent)
                        Button("Start recording") {
                            perform {
                                guard self.host.beginMeetingCapture() else {
                                    throw NSError(domain: "MeetingCapture", code: 2, userInfo: [NSLocalizedDescriptionKey: "Finish the current dictation first."])
                                }
                                ownsMicrophone = true
                                do {
                                    try await capture.start(title: title.trimmingCharacters(in: .whitespacesAndNewlines))
                                    if let id = capture.current?.id { Self.activeIDs.insert(id) }
                                } catch {
                                    releaseMicrophone()
                                    throw error
                                }
                            }
                        }.disabled(!consent || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } header: { Text("Meeting details") } footer: { Text("Tell participants what will be recorded. Audio is sent to your configured transcription provider when you save.") }
                    ForEach(capture.unfinished) { meeting in
                        Section("Unfinished meeting") {
                            LabeledContent(meeting.journal.record.title) {
                                Text(meeting.journal.record.startedAt, style: .date)
                            }
                            Button("Recover and save") { save(meeting) }
                            Button("Discard recording", role: .destructive) { discarding = meeting }
                        }
                    }
                }
                if !capture.status.isEmpty { Text(capture.status).foregroundStyle(capture.state == .interrupted ? AnyShapeStyle(FlowTheme.attention) : AnyShapeStyle(.secondary)) }
                if let error { Text(error).foregroundStyle(FlowTheme.failure) }
                if working { ProgressView() }
            }
            .disabled(working)
            .navigationTitle("Record meeting")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(capture.current != nil || working)
                }
            }
            .interactiveDismissDisabled(capture.current != nil || working)
            .onDisappear {
                if let id = capture.current?.id { Self.activeIDs.remove(id) }
                if ownsMicrophone {
                    capture.pause()
                    releaseMicrophone()
                }
            }
            .confirmationDialog("Discard this recording?", isPresented: Binding(
                get: { discarding != nil }, set: { if !$0 { discarding = nil } }
            ), presenting: discarding) { meeting in
                Button("Discard recording", role: .destructive) {
                    let wasRecording = meeting === capture.current
                    do {
                        try capture.discard(meeting)
                        Self.activeIDs.remove(meeting.id)
                        onChange()
                        if wasRecording { releaseMicrophone(); dismiss() }
                    } catch { self.error = error.localizedDescription }
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("The recorded audio will be permanently removed.") }
        }
    }

    private func save(_ meeting: MeetingRecording) {
        perform {
            Self.activeIDs.insert(meeting.id)
            defer { Self.activeIDs.remove(meeting.id) }
            // Saving stops the capture first, whether or not the transcript then works.
            defer { releaseMicrophone() }
            let unreadable = try await capture.save(meeting)
            onChange()
            // Stay open when there is something to read.
            if unreadable == 0 { dismiss() }
        }
    }

    private func releaseMicrophone() {
        if ownsMicrophone {
            host.endMeetingCapture()
            ownsMicrophone = false
        }
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            do { try await operation(); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}
#endif
