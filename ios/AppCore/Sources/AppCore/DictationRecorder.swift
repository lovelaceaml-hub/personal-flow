#if os(iOS)
import AVFoundation

/// Records Quick Notes and meetings from the iPhone microphone to 16 kHz PCM WAV.
///
/// Each recording gets a new engine, and the microphone is released when it ends, so no stale
/// format or audio session outlives a note.
@MainActor
final class DictationRecorder {

    enum RecorderError: Error, LocalizedError {
        case microphoneDenied
        case sessionFailed(String)
        case engineFailed(String)
        case formatUnavailable(String)

        var errorDescription: String? {
            switch self {
            case .microphoneDenied:
                return "Personal Flow needs the microphone. Settings › Personal Flow › Microphone."
            case .sessionFailed(let detail): return "Could not start the audio session. \(detail)"
            case .engineFailed(let detail): return "Could not start recording. \(detail)"
            case .formatUnavailable(let detail): return "The microphone did not become ready. \(detail)"
            }
        }
    }

    enum Use {
        case note, meeting

        var mode: AVAudioSession.Mode { self == .note ? .measurement : .default }
        var options: AVAudioSession.CategoryOptions {
            self == .note
                ? [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]
                : [.allowBluetoothHFP, .defaultToSpeaker]
        }
    }

    /// The input format changed or its engine stopped, for example when AirPods connect. Call
    /// `rebuildInput` to continue in the same file.
    var onInputChange: (() -> Void)?

    private var engine: AVAudioEngine?
    private var installedFormat: AVAudioFormat?
    private var inputObserver: ObserverToken?
    private var writer: RecordingWriter?
    /// Holds the writer for the realtime thread. A plain property on this @MainActor class
    /// could not be read from an audio tap without either an isolation trap or an unchecked
    /// escape hatch; a small locked box is the honest version of the same thing.
    private let writerBox = WriterBox()

    /// Audio written to the current file. It stops when the microphone does, unlike a clock.
    var capturedSeconds: Double { writer?.seconds ?? 0 }
    func takeLevel() -> Float { writer?.takeLevel() ?? 0 }

    // MARK: - Permission

    static func microphoneStatus() -> AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    @discardableResult
    static func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    // MARK: - Recording

    func start(to url: URL, use: Use, onPCM16Chunk: (@Sendable (Data) -> Void)? = nil) throws {
        guard Self.microphoneStatus() == .granted else { throw RecorderError.microphoneDenied }
        _ = finish()

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: use.mode, options: use.options)
            try session.setActive(true)
        } catch {
            throw RecorderError.sessionFailed(error.localizedDescription)
        }

        let engine = AVAudioEngine()
        self.engine = engine
        do {
            let writer = try RecordingWriter(url: url, onPCM16Chunk: onPCM16Chunk)
            self.writer = writer
            writerBox.set(writer)
            try installTap(on: engine)
            engine.prepare()
            try engine.start()
        } catch {
            cancel()
            throw error is RecorderError ? error : RecorderError.engineFailed(error.localizedDescription)
        }
        inputObserver = ObserverToken(NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.onInputChange?() }
        })
    }

    /// Reconnects the tap after the input changed. The file stays open, so the recording continues.
    func rebuildInput() throws {
        guard let engine, writer != nil else { return }
        if engine.isRunning, engine.inputNode.inputFormat(forBus: 0) == installedFormat { return }
        engine.stop()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try installTap(on: engine)
            engine.prepare()
            try engine.start()
        } catch {
            throw RecorderError.engineFailed(error.localizedDescription)
        }
    }

    /// Finishes the current file and keeps recording into `url` with no gap.
    func rotate(to url: URL) throws -> CapturedAudio? { try writer?.rotate(to: url) }

    /// Closes the file, releases the microphone and reports what was captured. Returns nil when
    /// nothing was being recorded.
    @discardableResult
    func finish() -> CapturedAudio? {
        // Detach the tap from the writer BEFORE closing it. The other order leaves the
        // realtime thread still handing buffers to a writer that has already been marked
        // closed, and those buffers are dropped — up to one buffer period (~85 ms) of the
        // end of the sentence. Found by the Phase 3 review.
        writerBox.set(nil)
        let captured = writer?.close()
        writer = nil
        guard let engine else { return captured }
        inputObserver = nil
        removeTap(from: engine)
        engine.stop()
        self.engine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        return captured
    }

    /// Throws the recording away — the file is deleted, not left half-written for someone
    /// to find and upload later.
    func cancel() {
        if let captured = finish() { try? FileManager.default.removeItem(at: captured.url) }
    }

    // MARK: - Tap

    /// On real hardware (never in the simulator) `inputFormat(forBus:)` can report
    /// 0 channels / 0 Hz for a moment after the session activates, while the route settles.
    /// Calling `installTap` with that format raises an **Objective-C exception**, which
    /// `try`/`catch` cannot stop and which kills the app instantly with no log line. So the
    /// format is validated before `installTap` is ever reached, and a brief retry beats a
    /// crash. (First hit on real hardware 2026-08-05, Phase 0B.)
    private func installTap(on engine: AVAudioEngine) throws {
        let input = engine.inputNode
        var format = input.inputFormat(forBus: 0)
        var attempt = 0
        while (format.sampleRate <= 0 || format.channelCount == 0) && attempt < 10 {
            Thread.sleep(forTimeInterval: 0.05)
            format = input.inputFormat(forBus: 0)
            attempt += 1
        }
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw RecorderError.formatUnavailable("\(format.sampleRate) Hz / \(format.channelCount) ch")
        }

        removeTap(from: engine)
        // Two things here are load-bearing, and both come from the Phase 0B crash.
        //
        // `@Sendable`: written inside a method of a @MainActor class, Swift otherwise
        // infers MainActor isolation for this closure and inserts a runtime queue check.
        // installTap's block runs on Core Audio's realtime thread, so the check fails and
        // traps (EXC_BREAKPOINT) — the app dies instantly, with no catchable error and no
        // log line. Confirmed from a symbolicated device crash log, 2026-08-05.
        //
        // Capturing `writerBox` and never `self`: capturing a @MainActor class here is the
        // same trap wearing a different hat, and it compiles just as cleanly.
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable [writerBox] buffer, _ in
            // Realtime audio thread. Copy the buffer and hand it off — no allocation-heavy
            // work, no file IO, and above all no main-actor hop.
            writerBox.append(buffer)
        }
        installedFormat = format
    }

    private func removeTap(from engine: AVAudioEngine) {
        guard installedFormat != nil else { return }
        engine.inputNode.removeTap(onBus: 0)
        installedFormat = nil
    }
}

/// A lock-guarded slot the audio tap can read without touching main-actor state.
private final class WriterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var writer: RecordingWriter?

    func set(_ next: RecordingWriter?) {
        lock.withLock { writer = next }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        // Detaching must wait for the in-flight buffer to join the queue. Disk IO stays off the tap.
        lock.withLock { writer?.append(buffer) }
    }
}

/// Removes a block-based observer when its owner goes away.
final class ObserverToken: @unchecked Sendable {
    private let token: any NSObjectProtocol
    init(_ token: any NSObjectProtocol) { self.token = token }
    deinit { NotificationCenter.default.removeObserver(token) }
}
#endif
