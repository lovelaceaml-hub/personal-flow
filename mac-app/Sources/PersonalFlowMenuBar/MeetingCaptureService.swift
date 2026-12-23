import AppKit
import AVFoundation
import Combine
import Foundation
import PersonalFlowContracts
import PersonalFlowCore

enum MeetingCaptureError: LocalizedError {
    case consentRequired, microphonePermission, systemPermission, noDisplay, busy, unreadableAudio
    var errorDescription: String? {
        switch self {
        case .consentRequired: "Confirm that everyone has agreed before recording."
        case .microphonePermission: "Microphone access is required."
        case .systemPermission: "Enable Screen Recording access in System Settings before capturing system audio."
        case .noDisplay: "No display is available for system audio capture."
        case .busy: "A recording is already active."
        case .unreadableAudio: "Part of this recording cannot be read. Everything else is saved in Meetings."
        }
    }
}

/// Audio stays in a private recovery directory until its transcript has been saved.
@MainActor
final class MeetingCaptureService: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var level: Float = 0
    @Published private(set) var status = "Ready"
    @Published private(set) var currentRecord: MeetingRecord?
    @Published private(set) var recoverableRecords: [MeetingRecord] = []
    var canStart: (() -> Bool)?
    var isBusy: Bool { isRecording || transitioning }
    /// Dictation can start again as soon as the microphone is free, while the transcript is still saving.
    var holdsMicrophone: Bool { isBusy && !transcribing }

    private let archive: MeetingArchive
    private let coordinator: DictationCoordinator
    private let recoveryRoot: URL
    private var directory: URL?
    private var microphone: AudioRecorder?
    private var system: MeetingSystemAudio?
    private var inputGeneration: UUID?
    private var segmentURL: URL?
    private var segmentStart: TimeInterval = 0
    private var activeStart: Date?
    private var timer: Task<Void, Never>?
    private var worker: Task<Void, Never>?
    private var pending: [MeetingAudioChunk] = []
    private var seenChunks: Set<URL> = []
    private var transitioning = false
    private var transcribing = false
    private var systemRequested = false

    init(archive: MeetingArchive, coordinator: DictationCoordinator) {
        self.archive = archive
        self.coordinator = coordinator
        self.recoveryRoot = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PersonalFlow/MeetingCapture", isDirectory: true)
    }

    func start(title: String, consent: Bool, systemAudio: Bool) async throws {
        guard consent else { throw MeetingCaptureError.consentRequired }
        guard !isBusy, canStart?() != false else { throw MeetingCaptureError.busy }
        transitioning = true
        defer { transitioning = false }
        pending.removeAll()
        failed.removeAll()
        seenChunks.removeAll()
        if Permissions.microphoneUndetermined() {
            NSApp.activate(ignoringOtherApps: true)
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
        guard Permissions.microphoneGranted() else { throw MeetingCaptureError.microphonePermission }
        let record = MeetingRecord(title: title)
        let dir = recoveryRoot.appendingPathComponent(record.id.uuidString, isDirectory: true)
        guard recoveryRoot.standardizedFileURL.path == recoveryRoot.resolvingSymlinksInPath().standardizedFileURL.path else {
            throw CocoaError(.fileWriteNoPermission)
        }
        try FileManager.default.createDirectory(at: recoveryRoot, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: recoveryRoot.path)
        var privateRoot = recoveryRoot
        var resourceValues = URLResourceValues()
        resourceValues.isExcludedFromBackup = true
        try? privateRoot.setResourceValues(resourceValues)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        directory = dir
        currentRecord = record
        elapsed = 0
        systemRequested = systemAudio
        do {
            try writeRecord()
            try await startInputs()
            isRecording = true
            isPaused = false
            status = systemAudio ? "Recording microphone and system audio" : "Recording microphone"
            startTimer()
        } catch {
            await stopInputs()
            await worker?.value
            if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil),
               !files.contains(where: { $0.pathExtension == "wav" }) {
                try? FileManager.default.removeItem(at: dir)
            }
            status = error.localizedDescription
            directory = nil
            currentRecord = nil
            refreshRecovery()
            throw error
        }
    }

    func pause() async {
        guard isRecording, !isPaused, !transitioning else { return }
        transitioning = true
        defer { transitioning = false }
        updateElapsed()
        activeStart = nil
        timer?.cancel()
        timer = nil
        await stopInputs()
        isPaused = true
        level = 0
        status = "Paused"
    }

    func resume() async throws {
        guard isRecording, isPaused, !transitioning else { return }
        transitioning = true
        defer { transitioning = false }
        do {
            try await startInputs()
            isPaused = false
            status = systemRequested ? "Recording microphone and system audio" : "Recording microphone"
            startTimer()
        } catch {
            await stopInputs()
            status = error.localizedDescription
            throw error
        }
    }

    func stop() async throws -> MeetingRecord? {
        guard isRecording, !transitioning else { return currentRecord }
        transitioning = true
        defer { transitioning = false }
        updateElapsed()
        activeStart = nil
        timer?.cancel()
        timer = nil
        await stopInputs()
        isRecording = false
        isPaused = false
        level = 0
        status = "Saving transcript"
        transcribing = true
        defer { transcribing = false }
        await drain()
        do {
            if let currentRecord { try await archive.save(currentRecord) }
        } catch {
            directory = nil
            status = "Could not save transcript. The audio is kept."
            refreshRecovery()
            throw error
        }
        status = pending.isEmpty ? "Saved" : "Saved partial transcript. Audio is available for retry."
        let result = currentRecord
        if pending.isEmpty, let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
        refreshRecovery()
        return result
    }

    func discard() async {
        guard !transitioning else { return }
        transitioning = true
        defer { transitioning = false }
        timer?.cancel()
        timer = nil
        activeStart = nil
        await stopInputs()
        isRecording = false
        isPaused = false
        await worker?.value
        if let directory { try? FileManager.default.removeItem(at: directory) }
        if let currentRecord { try? await archive.delete(currentRecord.id) }
        pending.removeAll()
        currentRecord = nil
        directory = nil
        level = 0
        status = "Discarded"
    }

    private func startInputs() async throws {
        guard let directory else { return }
        status = "Starting capture"
        if systemRequested {
            let input = MeetingSystemAudio()
            let generation = UUID()
            inputGeneration = generation
            try await input.start(directory: directory, offset: elapsed, onChunk: { [weak self] chunk in
                    Self.persistChunk(chunk)
                    Task { @MainActor in
                        guard self?.directory?.standardizedFileURL.path == chunk.url.deletingLastPathComponent().standardizedFileURL.path else { return }
                        self?.enqueue(chunk)
                    }
                }, onFailure: { [weak self] in
                    Task { @MainActor in
                        guard let self, self.inputGeneration == generation, let stopped = self.system else { return }
                        // His own voice matters more than an all-or-nothing recording.
                        self.system = nil
                        self.status = "System audio stopped. Still recording the microphone."
                        await stopped.stop()
                    }
                })
            system = input
        }
        do {
            try startMicrophone(in: directory)
        } catch {
            if let system { await system.stop() }
            system = nil
            throw error
        }
        activeStart = Date()
    }

    private func startMicrophone(in directory: URL) throws {
        let recorder = AudioRecorder()
        let url = Self.microphoneURL(in: directory)
        try recorder.start(requestID: UUID(), url: url)
        microphone = recorder
        segmentURL = url
        segmentStart = elapsed
    }

    /// Whatever was captured is kept, even when the microphone failed partway.
    private func finishMicrophone() {
        guard let microphone, let url = segmentURL else { return }
        let result = microphone.stopAndFinalize()
        self.microphone = nil
        segmentURL = nil
        if case .failure = result { status = "Microphone interrupted. Partial audio kept." }
        let seconds = (try? result.get())?.seconds ?? WAVRepair.repairedSeconds(url) ?? 0
        keep(AudioRecorder.Recording(url: url, seconds: seconds))
    }

    /// Start a new part every 20 seconds without closing the microphone, so no words are lost.
    private func rotateMicrophone(in directory: URL) throws {
        guard let microphone else { throw AudioRecorder.RecorderError.notRecording }
        let next = Self.microphoneURL(in: directory)
        let finished = try microphone.rotate(to: next)
        segmentURL = next
        keep(finished)
        segmentStart = elapsed
        guard finished.seconds > 0 else { throw AudioRecorder.RecorderError.emptyRecording }
    }

    private func keep(_ part: AudioRecorder.Recording) {
        guard part.seconds > 0 else {
            try? FileManager.default.removeItem(at: part.url)
            return
        }
        let chunk = MeetingAudioChunk(url: part.url, source: .microphone, start: segmentStart, duration: part.seconds)
        Self.persistChunk(chunk)
        enqueue(chunk)
    }

    private static func microphoneURL(in directory: URL) -> URL {
        directory.appendingPathComponent("mic-\(UUID().uuidString).wav")
    }

    private func stopInputs() async {
        inputGeneration = nil
        finishMicrophone()
        if let system { await system.stop() }
        system = nil
        // The audio callback writes its sidecar before scheduling the main-actor callback.
        // Scan after stopping the stream so a queued callback cannot be missed at stop.
        if let directory,
           let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "json" && file.lastPathComponent != "record.json" {
                if let data = try? Data(contentsOf: file),
                   let chunk = try? JSONDecoder().decode(MeetingAudioChunk.self, from: data) {
                    enqueue(chunk)
                }
            }
        }
    }

    private func updateElapsed() {
        if let activeStart {
            elapsed += max(0, Date().timeIntervalSince(activeStart))
            self.activeStart = Date()
        }
    }

    private func startTimer() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, self.isRecording, !self.isPaused else { return }
                self.updateElapsed()
                self.level = self.microphone?.currentLevel ?? 0
                if self.elapsed - self.segmentStart >= 20, let directory = self.directory {
                    do { try self.rotateMicrophone(in: directory) }
                    catch {
                        await self.pause()
                        self.status = "Microphone interrupted. Partial audio kept."
                        return
                    }
                }
            }
        }
    }

    private nonisolated static func persistChunk(_ chunk: MeetingAudioChunk) {
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: chunk.url.path)
        guard let data = try? JSONEncoder().encode(chunk) else { return }
        let sidecar = chunk.url.appendingPathExtension("json")
        try? data.write(to: sidecar, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sidecar.path)
    }

    private func writeRecord() throws {
        guard let directory, let currentRecord else { return }
        try Self.writeJournal(currentRecord, to: directory.appendingPathComponent("record.json"))
    }

    private nonisolated static func writeJournal(_ record: MeetingRecord, to url: URL) throws {
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func enqueue(_ chunk: MeetingAudioChunk) {
        guard seenChunks.insert(chunk.url).inserted else { return }
        pending.append(chunk)
        if worker == nil {
            worker = Task { [weak self] in
                guard let self else { return }
                await self.processPending()
                self.worker = nil
            }
        }
    }

    private func processPending() async {
        // Failed chunks remain on disk for an explicit retry, without a tight retry loop.
        while let chunk = pending.first {
            pending.removeFirst()
            do {
                let text = try await transcribe(chunk.url)
                if var record = currentRecord {
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                       !record.segments.contains(where: { $0.id == Self.chunkID(chunk) }) {
                        record.segments.append(MeetingSegment(id: Self.chunkID(chunk), start: chunk.start, end: chunk.start + chunk.duration,
                                                              speaker: chunk.source.displayName, text: text))
                        record.segments.sort { $0.start < $1.start }
                    }
                    currentRecord = record
                    try writeRecord()
                    try await archive.save(record)
                    try? FileManager.default.removeItem(at: chunk.url.appendingPathExtension("json"))
                    try? FileManager.default.removeItem(at: chunk.url)
                }
            } catch {
                failed.append(chunk)
            }
        }
    }

    private var failed: [MeetingAudioChunk] = []

    private nonisolated static func chunkID(_ chunk: MeetingAudioChunk) -> UUID {
        MeetingRecoveryCatalog.chunkID(for: chunk.url) ?? UUID()
    }

    private func transcribe(_ url: URL) async throws -> String {
        do { return try await coordinator.transcribeMeetingChunk(audioURL: url) }
        catch let error as CloudError where error.code == "no_speech" { return "" }
    }

    /// Discover interrupted captures without making any network requests.
    func refreshRecovery() {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: recoveryRoot, includingPropertiesForKeys: nil)) ?? []
        recoverableRecords = dirs.compactMap { dir in
            guard dir != directory,
                  let data = try? Data(contentsOf: dir.appendingPathComponent("record.json")),
                  let record = try? JSONDecoder().decode(MeetingRecord.self, from: data) else { return nil }
            return record
        }.sorted { $0.startedAt > $1.startedAt }
    }

    /// Retry only on explicit user action. Closed chunks and any readable interrupted WAV survive.
    func retryRecovery(id: UUID) async throws {
        guard !transitioning, !isRecording else { throw MeetingCaptureError.busy }
        transitioning = true
        transcribing = true
        defer { transitioning = false; transcribing = false; refreshRecovery() }
        let dir = recoveryRoot.appendingPathComponent(id.uuidString, isDirectory: true)
        let journal = dir.appendingPathComponent("record.json")
        var record = try JSONDecoder().decode(MeetingRecord.self, from: Data(contentsOf: journal))
        // A part opened just before the app stopped can hold nothing at all.
        for url in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        where url.pathExtension == "wav" && WAVRepair.repairedSeconds(url) == 0 {
            try FileManager.default.removeItem(at: url)
        }
        let scan = try MeetingRecoveryCatalog.scan(directory: dir, startedAt: record.startedAt) { url in
            guard let seconds = WAVRepair.repairedSeconds(url) else { throw MeetingCaptureError.unreadableAudio }
            return seconds
        }
        for entry in scan.entries {
            let url = entry.chunk.url
            let sidecar = url.appendingPathExtension("json")
            let chunk = entry.chunk
            let chunkID = entry.id
            if !record.segments.contains(where: { $0.id == chunkID }) {
                let text = try await transcribe(url)
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    record.segments.append(MeetingSegment(id: chunkID, start: chunk.start,
                        end: chunk.start + chunk.duration, speaker: chunk.source.displayName, text: text))
                    record.segments.sort { $0.start < $1.start }
                }
                try Self.writeJournal(record, to: journal)
            }
            try await archive.save(record)
            try? FileManager.default.removeItem(at: sidecar)
            try? FileManager.default.removeItem(at: url)
        }
        try await archive.save(record)
        guard scan.unreadable.isEmpty else { throw MeetingCaptureError.unreadableAudio }
        try FileManager.default.removeItem(at: dir)
    }

    func discardRecovery(id: UUID) throws {
        guard !transitioning, !isRecording else { throw MeetingCaptureError.busy }
        let dir = recoveryRoot.appendingPathComponent(id.uuidString, isDirectory: true)
        if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
        refreshRecovery()
    }

    func canDeleteMeeting(id: UUID) -> Bool {
        !isBusy && worker == nil
    }

    private func drain() async {
        await worker?.value
        if !failed.isEmpty {
            pending.append(contentsOf: failed)
            failed.removeAll()
            status = "Saved partial transcript. Audio is available for retry."
        }
    }
}
