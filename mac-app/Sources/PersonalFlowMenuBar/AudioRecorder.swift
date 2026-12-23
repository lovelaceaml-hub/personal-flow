import AVFoundation
import Foundation
import PersonalFlowContracts
import PersonalFlowCore

/// Records 16 kHz mono PCM16 straight to disk, so a dictation can always be retried.
///
/// NOT a `@MainActor` type, and the tap closure is explicitly `@Sendable`. Swift silently infers
/// `@MainActor` isolation for a closure written inside a `@MainActor` class, but Core Audio calls
/// the tap on its own thread, and the mismatch crashes on real hardware only.
final class AudioRecorder: @unchecked Sendable {

    struct Recording {
        let url: URL
        let seconds: Double
    }

    /// Made fresh for every recording. A reused engine keeps the previous microphone's format, and
    /// fails or records silence after the input changes between dictations.
    private var engine = AVAudioEngine()
    private var configurationObserver: (any NSObjectProtocol)?
    private let lock = NSLock()

    // Touched by both the tap and the main thread, always under `lock`.
    private var file: AVAudioFile?
    private var url: URL?
    private var requestID: UUID?
    private var converter: AVAudioConverter?
    private var startedAt: Timestamp = 0
    private var frames: AVAudioFramePosition = 0
    private var unusableSeconds: Double = 0
    private var writeFailed = false
    private var integrity = CaptureIntegrity()
    private var smoothedLevel: Float = 0
    private var onPCM16Chunk: (@Sendable (Data) -> Void)?

    private static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true
    )!

    var isRecording: Bool { lock.withLock { requestID != nil } }
    var currentLevel: Float { lock.withLock { smoothedLevel } }

    var currentRouteName: String {
        AVCaptureDevice.default(for: .audio)?.localizedName ?? "Default Microphone"
    }

    /// Something he should know while still speaking, not after.
    var trouble: String? {
        lock.withLock {
            guard requestID != nil else { return nil }
            if integrity.isDeviceLost { return "Microphone disconnected" }
            if writeFailed { return "Cannot save audio. Check free storage." }
            let waited = ProcessInfo.processInfo.systemUptime - startedAt
            return frames == 0 && waited > 1.5 ? "No sound from the microphone" : nil
        }
    }

    // MARK: - Lifecycle

    func start(requestID: UUID, url: URL, onPCM16Chunk: (@Sendable (Data) -> Void)? = nil) throws {
        // Dictation and Voice Edit share this object. `FlowGate` keeps them apart; this makes
        // overwriting a live recording impossible rather than merely unlikely.
        guard !isRecording else {
            FlowLog.failure("audio.already_recording", code: .busyTimeout, requestID: requestID)
            throw RecorderError.alreadyRecording
        }
        // Without permission the engine starts happily and records nothing.
        guard Permissions.microphoneGranted() else {
            FlowLog.failure("audio.no_permission", code: .microphoneDenied, requestID: requestID)
            throw RecorderError.microphoneDenied
        }
        engine = AVAudioEngine()
        guard engine.inputNode.inputFormat(forBus: 0).sampleRate > 0 else { throw RecorderError.noInputDevice }

        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let file = try Self.makeFile(url)
        lock.withLock {
            self.file = file
            self.url = url
            self.requestID = requestID
            self.onPCM16Chunk = onPCM16Chunk
            converter = nil
            startedAt = ProcessInfo.processInfo.systemUptime
            frames = 0
            unusableSeconds = 0
            writeFailed = false
            integrity = CaptureIntegrity()
        }
        observeConfigurationChanges()
        do {
            try startEngine()
        } catch {
            close()
            try? FileManager.default.removeItem(at: url)
            FlowLog.failure("audio.start_failed", code: .audioCorrupt, requestID: requestID)
            throw RecorderError.engineStartFailed
        }
        FlowLog.event("audio.started", requestID: requestID)
    }

    /// Stops and closes the file. A failure leaves whatever was captured on disk for the caller
    /// to keep or delete.
    func stopAndFinalize(requestID: UUID? = nil) -> Result<Recording, any Error> {
        let (id, url, frames, verdict, failed) = lock.withLock {
            (self.requestID, self.url, self.frames, integrity.verdict(),
             writeFailed || unusableSeconds > CaptureIntegrity.maxRecoveredGap)
        }
        guard let id, let url, requestID == nil || requestID == id else {
            return .failure(RecorderError.notRecording)
        }
        close()
        guard frames > 0 else { return .failure(RecorderError.emptyRecording) }
        if failed {
            FlowLog.failure("audio.incomplete", code: .audioCorrupt, requestID: id)
            return .failure(RecorderError.incomplete)
        }
        switch verdict {
        case .incomplete:
            FlowLog.failure("audio.incomplete", code: .audioCorrupt, requestID: id)
            return .failure(RecorderError.incomplete)
        case .recoveredWithGap(let seconds):
            FlowLog.measurement("audio.route_gap_ms", requestID: id, value: Int(seconds * 1000))
        case .complete:
            break
        }
        let seconds = Double(frames) / Self.targetFormat.sampleRate
        FlowLog.measurement("audio.finalized_ms", requestID: id, value: Int(seconds * 1000))
        return .success(Recording(url: url, seconds: seconds))
    }

    /// Continue in a new file without stopping the microphone, so no words fall between the two.
    /// Returns the finished part.
    func rotate(to next: URL) throws -> Recording {
        let file = try Self.makeFile(next)
        let (finished, count) = try lock.withLock {
            guard let url else { throw RecorderError.notRecording }
            defer { self.file = file; self.url = next; frames = 0 }
            return (url, frames)
        }
        return Recording(url: finished, seconds: Double(count) / Self.targetFormat.sampleRate)
    }

    /// Stop without reporting anything. With a request ID, only that recording is stopped.
    func discard(requestID: UUID? = nil) {
        guard let current = lock.withLock({ self.requestID }), requestID == nil || requestID == current else { return }
        close()
    }

    // MARK: - Capture

    private static func makeFile(_ url: URL) throws -> AVAudioFile {
        try? FileManager.default.removeItem(at: url)
        return try AVAudioFile(
            forWriting: url, settings: targetFormat.settings, commonFormat: .pcmFormatInt16, interleaved: true
        )
    }

    private func startEngine() throws {
        engine.inputNode.removeTap(onBus: 0)
        // No fixed format: the tap follows the microphone, and `append` converts whatever arrives.
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { @Sendable [weak self] buffer, _ in
            self?.append(buffer)
        }
        engine.prepare()
        try engine.start()
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        let output: (chunk: Data, send: @Sendable (Data) -> Void)? = lock.withLock {
            guard let file, buffer.frameLength > 0, buffer.format.sampleRate > 0 else { return nil }
            if converter?.inputFormat != buffer.format {
                converter = AVAudioConverter(from: buffer.format, to: Self.targetFormat)
            }
            guard let converted = convert(buffer) else {
                // Skip a buffer that cannot be converted, and start clean on the next one.
                converter = nil
                unusableSeconds += Double(buffer.frameLength) / buffer.format.sampleRate
                return nil
            }
            guard converted.frameLength > 0, let samples = converted.int16ChannelData?[0] else { return nil }
            do {
                try file.write(from: converted)
            } catch {
                writeFailed = true
                return nil
            }
            let count = Int(converted.frameLength)
            frames += AVAudioFramePosition(count)
            updateLevel(samples, count: count)
            return onPCM16Chunk.map {
                (Data(bytes: samples, count: count * MemoryLayout<Int16>.size), $0)
            }
        }
        if let output { output.send(output.chunk) }
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        let ratio = Self.targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let converter,
              let output = AVAudioPCMBuffer(pcmFormat: Self.targetFormat, frameCapacity: capacity) else { return nil }
        var error: NSError?
        let source = SingleBufferSource(buffer)
        converter.convert(to: output, error: &error) { _, status in source.next(status) }
        return error == nil ? output : nil
    }

    private func updateLevel(_ samples: UnsafePointer<Int16>, count: Int) {
        var sum: Double = 0
        for i in 0..<count {
            let sample = Double(samples[i]) / 32768
            sum += sample * sample
        }
        let scaled = Float(min(1, sqrt(sum / Double(count)) * 5.2))
        smoothedLevel = smoothedLevel * 0.55 + scaled * 0.45
    }

    private func close() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        configurationObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.withLock {
            // Releasing the file writes its header. Holding the lock means no buffer is mid-write.
            file = nil
            url = nil
            requestID = nil
            converter = nil
            onPCM16Chunk = nil
            smoothedLevel = 0
        }
    }

    // MARK: - Route changes (AirPods in or out while speaking)

    private func observeConfigurationChanges() {
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            self?.recover(attempt: 0)
        }
    }

    /// The engine stops itself when the input changes. The file stays open, so the dictation carries
    /// on. A new microphone can take a moment to appear, so try again for a few seconds; a gap that
    /// lasts too long marks the recording incomplete.
    private func recover(attempt: Int) {
        guard let id = lock.withLock({ requestID }), !engine.isRunning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lock.withLock { integrity.deviceLost(at: now) }
        if engine.inputNode.inputFormat(forBus: 0).sampleRate > 0, (try? startEngine()) != nil {
            lock.withLock { integrity.deviceRecovered(at: ProcessInfo.processInfo.systemUptime) }
            FlowLog.event("audio.route_recovered", requestID: id)
            return
        }
        FlowLog.event("audio.input_device_lost", requestID: id)
        guard attempt < 20 else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, self.lock.withLock({ self.requestID }) == id else { return }
            self.recover(attempt: attempt + 1)
        }
    }

    /// Hands one captured buffer to `AVAudioConverter` exactly once. Only ever touched from the
    /// single synchronous `convert` call that created it.
    private final class SingleBufferSource: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?

        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            defer { buffer = nil }
            status.pointee = buffer == nil ? .noDataNow : .haveData
            return buffer
        }
    }

    enum RecorderError: LocalizedError {
        case alreadyRecording, microphoneDenied, noInputDevice, engineStartFailed
        case emptyRecording, notRecording, incomplete

        var errorDescription: String? {
            switch self {
            case .alreadyRecording: return "Finish the current recording first."
            case .microphoneDenied: return "Microphone access is off."
            case .noInputDevice: return "No microphone is connected."
            case .engineStartFailed: return "The microphone could not start. Try again."
            case .emptyRecording, .notRecording: return "Nothing was recorded. Check the microphone."
            case .incomplete: return "The microphone cut out. What it heard is saved."
            }
        }
    }
}

/// Holds the first moments of audio until the live connection exists, so recording can start
/// before the app looks up the field, the dictionary and the keys.
final class ChunkRelay: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [Data]? = []
    private var streamer: (any RealtimeTranscriptionStreamer)?

    func enqueue(_ chunk: Data) {
        lock.withLock {
            if let streamer { streamer.enqueuePCM16_16kHz(chunk) } else { waiting?.append(chunk) }
        }
    }

    /// Pass nil when there is no live connection. Later audio is then dropped here; it is on disk.
    func connect(_ streamer: (any RealtimeTranscriptionStreamer)?) {
        lock.withLock {
            if let streamer { waiting?.forEach { streamer.enqueuePCM16_16kHz($0) } }
            waiting = nil
            self.streamer = streamer
        }
    }
}
