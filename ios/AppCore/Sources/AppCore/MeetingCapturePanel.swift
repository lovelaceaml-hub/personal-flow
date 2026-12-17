#if os(iOS)
import AVFoundation
import SwiftUI
import PersonalFlowContracts

private struct MeetingJournal: Codable {
    struct Chunk: Codable {
        var filename: String
        var start: TimeInterval
        var duration: TimeInterval
    }
    var record: MeetingRecord
    var chunks: [Chunk] = []
    var activeFile: String?
    var activeStart: TimeInterval = 0
}

@MainActor
private final class PhoneMeetingCapture: ObservableObject {
    @Published var recording = false
    @Published var paused = false
    @Published var elapsed: TimeInterval = 0
    @Published var level: Float = 0
    @Published var recoverable = false
    @Published var busy = false
    @Published var status = ""
    private var journal: MeetingJournal?
    var meetingID: UUID? { journal?.record.id }
    private var recorder: AVAudioRecorder?
    private var timer: Task<Void, Never>?
    private var lastTick: Date?
    private let archive: MeetingArchive
    private let coordinator: DictationCoordinator
    private let folder: URL
    private var interruption: NSObjectProtocol?

    init(archive: MeetingArchive, coordinator: DictationCoordinator) {
        self.archive = archive
        self.coordinator = coordinator
        folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PersonalFlow/MeetingCapture", isDirectory: true)
        if let data = try? Data(contentsOf: folder.appendingPathComponent("journal.json")),
           let saved = try? JSONDecoder().decode(MeetingJournal.self, from: data) {
            journal = saved
            recoverable = true
            status = "An unfinished meeting is available."
        }
        interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            if type == AVAudioSession.InterruptionType.began.rawValue {
                Task { @MainActor in self?.pause(interrupted: true) }
            }
        }
    }

    private func persist() throws {
        guard let journal else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        try JSONEncoder().encode(journal).write(to: folder.appendingPathComponent("journal.json"),
            options: [.atomic, .completeFileProtectionUnlessOpen])
    }

    func start(title: String, consent: Bool) async throws {
        guard consent, !recording, !recoverable else { throw CocoaError(.userCancelled) }
        guard await AVAudioApplication.requestRecordPermission() else {
            throw NSError(domain: "MeetingCapture", code: 1, userInfo: [NSLocalizedDescriptionKey: "Microphone permission is required."])
        }
        journal = MeetingJournal(record: MeetingRecord(title: title))
        elapsed = 0
        do { try beginChunk() }
        catch {
            recorder?.stop()
            recorder = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            recoverable = FileManager.default.fileExists(atPath: folder.appendingPathComponent("journal.json").path)
            if !recoverable { journal = nil }
            throw error
        }
        recording = true
        paused = false
        status = "Recording microphone"
        startTimer()
    }

    private func beginChunk() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try session.setActive(true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = UUID().uuidString + ".wav"
        journal?.activeFile = name
        journal?.activeStart = elapsed
        try persist()
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000,
            AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false
        ]
        let next = try AVAudioRecorder(url: folder.appendingPathComponent(name), settings: settings)
        next.isMeteringEnabled = true
        guard next.record() else { throw CocoaError(.fileWriteUnknown) }
        recorder = next
        lastTick = Date()
    }

    private func tick() {
        if let lastTick {
            elapsed += max(0, Date().timeIntervalSince(lastTick))
            self.lastTick = Date()
        }
        recorder?.updateMeters()
        let power = recorder?.averagePower(forChannel: 0) ?? -160
        level = max(0, min(1, (power + 60) / 60))
    }

    private func closeChunk() throws {
        tick()
        timer?.cancel()
        timer = nil
        recorder?.stop()
        recorder = nil
        lastTick = nil
        level = 0
        if let name = journal?.activeFile, let start = journal?.activeStart {
            let url = folder.appendingPathComponent(name)
            let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0
            if size > 44 {
                journal?.chunks.append(.init(filename: name, start: start, duration: max(0, elapsed - start)))
            } else { try? FileManager.default.removeItem(at: url) }
            journal?.activeFile = nil
        }
        try persist()
    }

    private func startTimer() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, self.recording, !self.paused else { return }
                self.tick()
                if self.elapsed - (self.journal?.activeStart ?? 0) >= 20 {
                    do {
                        try self.closeChunk()
                        try self.beginChunk()
                        self.startTimer()
                    } catch {
                        self.pause(interrupted: true)
                        self.status = "Recording interrupted. Your audio was retained."
                    }
                    return
                }
            }
        }
    }

    func pause(interrupted: Bool = false) {
        guard recording, !paused else { return }
        do { try closeChunk(); status = interrupted ? "Recording interrupted. Resume or save." : "Paused" }
        catch { status = error.localizedDescription }
        paused = true
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func resume() throws {
        guard recording, paused else { return }
        try beginChunk()
        paused = false
        status = "Recording microphone"
        startTimer()
    }

    func save() async throws {
        busy = true
        defer { busy = false }
        if recording && !paused { try closeChunk() }
        recording = false
        paused = false
        recoverable = true
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        // An interrupted process may leave an open WAV. Retain it as a recovery chunk.
        if let name = journal?.activeFile, let start = journal?.activeStart {
            let url = folder.appendingPathComponent(name)
            let file: AVAudioFile
            do {
                file = try AVAudioFile(forReading: url)
                guard file.processingFormat.sampleRate > 0 else { throw CocoaError(.fileReadCorruptFile) }
            } catch {
                throw NSError(domain: "MeetingCapture", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: "The interrupted audio could not be read. It has been retained for recovery."
                ])
            }
            let duration = Double(file.length) / file.processingFormat.sampleRate
            journal?.chunks.append(.init(filename: name, start: start, duration: duration))
            journal?.activeFile = nil
            try persist()
        }
        while let chunk = journal?.chunks.first {
            status = "Transcribing saved audio"
            let text = try await coordinator.transcribeMeetingChunk(audioURL: folder.appendingPathComponent(chunk.filename))
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                journal?.record.segments.append(MeetingSegment(start: chunk.start, end: chunk.start + chunk.duration, text: text))
            }
            journal?.chunks.removeFirst()
            try persist()
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(chunk.filename))
        }
        if let record = journal?.record { try await archive.save(record) }
        try? FileManager.default.removeItem(at: folder)
        journal = nil
        recoverable = false
        status = "Saved"
    }

    func discard() throws {
        timer?.cancel()
        recorder?.stop()
        recorder = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        journal = nil
        recording = false
        paused = false
        recoverable = false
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
    @State private var confirmDiscard = false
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
                if capture.recording {
                    Section("Capture") {
                        Label(capture.paused ? "Paused" : "Recording", systemImage: capture.paused ? "pause.circle" : "record.circle")
                        Text(String(format: "%02d:%02d", Int(capture.elapsed) / 60, Int(capture.elapsed) % 60))
                            .font(.title.monospacedDigit())
                        ProgressView(value: Double(capture.level)).tint(.teal).accessibilityLabel("Microphone level")
                        Button(capture.paused ? "Resume" : "Pause") {
                            do {
                                if capture.paused { try capture.resume() } else { capture.pause() }
                            } catch { self.error = error.localizedDescription }
                        }
                        Button("Stop and save") { save() }
                        Button("Discard recording", role: .destructive) { confirmDiscard = true }
                    }
                } else if capture.recoverable {
                    Section("Unfinished meeting") {
                        Button("Recover and save") { save() }
                        Button("Discard recording", role: .destructive) { confirmDiscard = true }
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
                                    try await capture.start(title: title.trimmingCharacters(in: .whitespacesAndNewlines), consent: consent)
                                    if let id = capture.meetingID { Self.activeIDs.insert(id) }
                                } catch {
                                    releaseMicrophone()
                                    throw error
                                }
                            }
                        }.disabled(!consent || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    } header: { Text("Meeting details") } footer: { Text("Tell participants what will be recorded. Audio is sent to your configured transcription provider when you save.") }
                }
                if !capture.status.isEmpty { Text(capture.status).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red) }
                if capture.busy || working { ProgressView() }
            }
            .disabled(capture.busy || working)
            .navigationTitle("Record meeting")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(capture.recording || capture.busy || working)
                }
            }
            .interactiveDismissDisabled(capture.recording || capture.busy || working)
            .onDisappear {
                if let id = capture.meetingID { Self.activeIDs.remove(id) }
                if ownsMicrophone {
                    capture.pause(interrupted: true)
                    releaseMicrophone()
                }
            }
            .confirmationDialog("Discard this recording?", isPresented: $confirmDiscard) {
                Button("Discard recording", role: .destructive) {
                    do { try capture.discard(); releaseMicrophone(); onChange(); dismiss() }
                    catch { self.error = error.localizedDescription }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("The recorded audio will be permanently removed.") }
        }
    }

    private func save() {
        perform {
            let id = capture.meetingID
            if let id { Self.activeIDs.insert(id) }
            defer { if let id { Self.activeIDs.remove(id) } }
            do {
                try await capture.save()
                releaseMicrophone()
                onChange()
                dismiss()
            } catch {
                if !capture.recording { releaseMicrophone() }
                throw error
            }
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
