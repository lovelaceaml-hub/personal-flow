import AVFoundation
import Foundation
import PersonalFlowCore

/// 16 kHz mono PCM16 capture straight to disk, using the AVAudioEngine + AVAudioConverter
/// loop proven on this Mac in Phase 0A (`spikes/macspike/Sources/FlowSpike/main.swift`).
///
/// The contract this class exists to keep: **the wav is fully written and CLOSED before the
/// POST is issued.** That single ordering is why a hung daemon, a crash, or a timeout can
/// never lose something Anthony said — the audio is already on disk and Retry can re-send it.
///
/// NOT a `@MainActor` type, and the tap closure is explicitly `@Sendable`. Phase 0B bug #1
/// (docs/HANDOFF.md): Swift silently infers `@MainActor` isolation for a closure written
/// inside a `@MainActor` class, and an `AVAudioEngine` tap actually runs on Core Audio's
/// realtime thread — the mismatch traps with `EXC_BREAKPOINT` on real hardware and never
/// reproduces in a simulator or a unit test.
final class AudioRecorder: @unchecked Sendable {

    struct Session {
        let requestID: UUID
        let url: URL
    }

    private let engine = AVAudioEngine()
    private let lock = NSLock()

    // Everything below is touched from BOTH the realtime tap and the main thread, so every
    // access goes through `lock`. The critical sections are a few pointer reads.
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var session: Session?
    private var captureError: String?
    private var integrity = CaptureIntegrity()
    private var smoothedLevel: Float = 0
    private var onPCM16Chunk: (@Sendable (Data) -> Void)?

    private var configurationObserver: (any NSObjectProtocol)?

    /// The target format (16 kHz mono PCM16 WAV).
    private static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true
    )!

    var isRecording: Bool {
        lock.lock(); defer { lock.unlock() }
        return session != nil
    }

    var currentLevel: Float {
        lock.lock(); defer { lock.unlock() }
        return smoothedLevel
    }

    var currentRouteName: String {
        AVCaptureDevice.default(for: .audio)?.localizedName ?? "Default Microphone"
    }

    static func availableMicrophones() -> [String] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        return discovery.devices.map(\.localizedName)
    }

    // MARK: - Lifecycle

    func start(requestID: UUID, url: URL, onPCM16Chunk: (@Sendable (Data) -> Void)? = nil) throws {
        // ONE recorder, and since Phase 4 two flows that want it (dictation and Command
        // Mode). `FlowGate` keeps them apart in the shell, but a second `start()` here
        // would silently replace the first session's file and converter — truncating a
        // recording in progress while both machines believed they owned it. This is the
        // backstop that makes that impossible rather than merely unlikely.
        if isRecording {
            FlowLog.failure("audio.already_recording", code: .busyTimeout, requestID: requestID)
            throw RecorderError.alreadyRecording
        }
        // Refuse rather than record silence. AVAudioEngine starts happily without a
        // microphone grant and hands back an empty file, which would look like a
        // transcription failure instead of a permission problem.
        guard Permissions.microphoneGranted() else {
            FlowLog.failure("audio.no_permission", code: .microphoneDenied, requestID: requestID)
            throw RecorderError.microphoneDenied
        }

        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try? FileManager.default.removeItem(at: url)

        let input = engine.inputNode
        let native = input.inputFormat(forBus: 0)
        guard native.sampleRate > 0, native.channelCount > 0 else {
            throw RecorderError.noInputDevice
        }
        guard let converter = AVAudioConverter(from: native, to: Self.targetFormat) else {
            throw RecorderError.converterUnavailable
        }
        let file = try AVAudioFile(
            forWriting: url, settings: Self.targetFormat.settings,
            commonFormat: .pcmFormatInt16, interleaved: true
        )

        lock.lock()
        self.file = file
        self.converter = converter
        self.session = Session(requestID: requestID, url: url)
        self.captureError = nil
        self.integrity = CaptureIntegrity()
        self.onPCM16Chunk = onPCM16Chunk
        lock.unlock()

        installTap(format: native)
        observeConfigurationChanges()

        engine.prepare()
        do {
            try engine.start()
        } catch {
            finishFile()
            throw RecorderError.engineStartFailed(error.localizedDescription)
        }
        FlowLog.event("audio.started", requestID: requestID)
    }

    /// Stops the engine and CLOSES the file, then reports the closed URL. Nothing may POST
    /// before this completion runs.
    func stopAndFinalize() -> Result<Session, any Error> {
        lock.lock()
        let session = self.session
        let error = self.captureError
        let verdict = self.integrity.verdict()
        lock.unlock()

        guard let session else { return .failure(RecorderError.notRecording) }

        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        finishFile()
        removeConfigurationObserver()

        if let error {
            return .failure(RecorderError.captureFailed(error))
        }
        // The microphone dropped and never came back (or was gone too long): what is on disk
        // stops part-way through what he said. Never hand that over as the whole dictation.
        switch verdict {
        case .incomplete(let reason):
            FlowLog.failure("audio.incomplete", code: .audioCorrupt, requestID: session.requestID)
            return .failure(RecorderError.incomplete(reason))
        case .recoveredWithGap(let seconds):
            FlowLog.measurement("audio.route_gap_ms", requestID: session.requestID, value: Int(seconds * 1000))
        case .complete:
            break
        }
        // A wav header alone is 44 bytes; anything at or below that holds no audio at all.
        let attributes = try? FileManager.default.attributesOfItem(atPath: session.url.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard size > 44 else {
            return .failure(RecorderError.emptyRecording)
        }
        FlowLog.measurement("audio.finalized", requestID: session.requestID, value: size)
        return .success(session)
    }

    /// Stop without keeping anything (Esc, or a stray tap that never became a dictation).
    ///
    /// - Parameter requestID: when given, the recording is only stopped if it is the one
    ///   named. Since Phase 4 two flows share this object, and an unconditional discard let
    ///   one flow's cancel silently stop the other flow's live recording.
    func discard(requestID: UUID? = nil) {
        lock.lock()
        let current = session?.requestID
        lock.unlock()
        guard current != nil else { return }
        if let requestID, current != requestID { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        finishFile()
        removeConfigurationObserver()
    }

    // MARK: - Capture

    private func installTap(format: AVAudioFormat) {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        // `@Sendable` is LOAD-BEARING here — see the class comment and docs/HANDOFF.md.
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { @Sendable [weak self] buffer, _ in
            self?.append(buffer)
        }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        guard let converter, let file else { lock.unlock(); return }
        let chunkCallback = self.onPCM16Chunk
        lock.unlock()

        let ratio = Self.targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let output = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: capacity) else {
            return
        }

        // The converter's input block is declared `@Sendable`, so the one-shot "here is the
        // buffer, then I have nothing more" state lives in a reference box rather than in
        // captured local vars. Same logic as the Phase 0A spike, expressed so Swift 6 can
        // see that it is safe.
        var conversionError: NSError?
        let source = SingleBufferSource(buffer)
        converter.convert(to: output, error: &conversionError) { _, status in
            source.next(status)
        }

        if let conversionError {
            record(failure: "convert:\(conversionError.code)")
            return
        }
        updateLevel(from: output)
        do {
            try file.write(from: output)
            if let chunkCallback, output.frameLength > 0, let ptr = output.int16ChannelData?[0] {
                let pcmData = Data(bytes: ptr, count: Int(output.frameLength) * MemoryLayout<Int16>.size)
                chunkCallback(pcmData)
            }
        } catch {
            record(failure: "write")
        }
    }

    private func updateLevel(from buffer: AVAudioPCMBuffer) {
        guard let samples = buffer.int16ChannelData?[0], buffer.frameLength > 0 else { return }
        let count = Int(buffer.frameLength)
        var sumSq: Double = 0
        for i in 0..<count {
            let s = Double(samples[i]) / 32768.0
            sumSq += s * s
        }
        let rms = Float(sqrt(sumSq / Double(count)))
        let scaled = min(1.0, max(0.0, rms * 5.2))
        lock.lock()
        smoothedLevel = smoothedLevel * 0.55 + scaled * 0.45
        lock.unlock()
    }

    private func record(failure: String) {
        lock.lock()
        if captureError == nil { captureError = failure }
        lock.unlock()
    }

    private func finishFile() {
        lock.lock()
        // Releasing the AVAudioFile is what flushes and closes it — the wav header is only
        // correct once this has happened.
        file = nil
        converter = nil
        session = nil
        onPCM16Chunk = nil
        smoothedLevel = 0
        lock.unlock()
    }

    // MARK: - Route changes (AirPods in or out mid-dictation)

    private func observeConfigurationChanges() {
        guard configurationObserver == nil else { return }
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            self?.recoverFromConfigurationChange()
        }
    }

    private func removeConfigurationObserver() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        configurationObserver = nil
    }

    /// Proven to fire on this Mac when AirPods connect or disconnect. The engine stops itself
    /// and the input format changes underneath us, so the tap and the converter both have to
    /// be rebuilt — but the FILE stays open, so the dictation continues instead of being lost.
    private func recoverFromConfigurationChange() {
        guard isRecording else { return }
        let native = engine.inputNode.inputFormat(forBus: 0)
        FlowLog.measurement("audio.route_changed", value: Int(native.sampleRate))
        guard native.sampleRate > 0 else {
            // The device vanished entirely. Another notification arrives when a new one
            // appears; until then there is nothing to rebuild. Mark the gap so a device that
            // never returns fails the capture instead of delivering a truncated recording.
            lock.lock()
            integrity.deviceLost(at: ProcessInfo.processInfo.systemUptime)
            lock.unlock()
            FlowLog.event("audio.input_device_lost")
            return
        }
        guard let rebuilt = AVAudioConverter(from: native, to: Self.targetFormat) else {
            record(failure: "converter_after_route_change")
            return
        }
        lock.lock()
        converter = rebuilt
        lock.unlock()

        installTap(format: native)
        if !engine.isRunning {
            engine.prepare()
            do {
                try engine.start()
                FlowLog.event("audio.route_recovered")
            } catch {
                record(failure: "restart_after_route_change")
                return
            }
        }
        // Capturing again on a live device: close any open gap.
        lock.lock()
        integrity.deviceRecovered(at: ProcessInfo.processInfo.systemUptime)
        lock.unlock()
    }

    /// Hands one captured buffer to `AVAudioConverter` exactly once. Only ever touched from
    /// the single synchronous `convert` call that created it, which is why `@unchecked` is
    /// honest here rather than a shortcut.
    private final class SingleBufferSource: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?

        init(_ buffer: AVAudioPCMBuffer) {
            self.buffer = buffer
        }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            guard let buffer else {
                status.pointee = .noDataNow
                return nil
            }
            self.buffer = nil
            status.pointee = .haveData
            return buffer
        }
    }

    enum RecorderError: LocalizedError {
        case alreadyRecording
        case microphoneDenied
        case noInputDevice
        case converterUnavailable
        case engineStartFailed(String)
        case captureFailed(String)
        case emptyRecording
        case notRecording
        case incomplete(CaptureIntegrity.Reason)

        var errorDescription: String? {
            switch self {
            case .alreadyRecording: return "something is already recording"
            case .microphoneDenied: return "microphone access is off"
            case .noInputDevice: return "no microphone available"
            case .converterUnavailable: return "unsupported input format"
            case .engineStartFailed(let detail): return "audio engine: \(detail)"
            case .captureFailed(let detail): return "capture: \(detail)"
            case .emptyRecording: return "nothing was recorded"
            case .notRecording: return "not recording"
            case .incomplete(.inputDeviceLost):
                return "the microphone disconnected mid-dictation, so the recording is incomplete"
            case .incomplete(.gapTooLong):
                return "the microphone dropped out mid-dictation, so part of the recording is missing"
            }
        }
    }
}
