#if os(iOS)
import AVFoundation
import Foundation

/// Captures a dictation to a file the daemon can use without touching ffmpeg.
///
/// The format is deliberate. `daemon/app/audio.py` calls 16 kHz mono PCM16 WAV "exactly
/// what the models want (the Mac app's format)" and skips the ffmpeg conversion entirely
/// for it — that is the hot path, and there is no reason the iPhone should take the slow
/// one. The microphone hands us 48 kHz float, so an `AVAudioConverter` does the resampling
/// here, where a CPU has cycles to spare, rather than on the Mac while Anthony waits.
///
/// **Whether the engine stays warm between dictations depends on the `SessionPolicy`.**
/// Under `.app` it does: activating a session and starting an engine costs a few hundred
/// milliseconds, and the app holds one session across many dictations. Under `.keyboard` it
/// deliberately does not — the keyboard stops the engine and deactivates the session after
/// every dictation, trading those milliseconds for an orange microphone indicator that is
/// lit only while he is actually speaking.
@MainActor
public final class DictationRecorder {

    public enum RecorderError: Error, LocalizedError {
        case microphoneDenied
        case sessionFailed(String)
        case engineFailed(String)
        case formatUnavailable(String)
        case notRecording

        public var errorDescription: String? {
            switch self {
            case .microphoneDenied:
                return "Personal Flow needs the microphone. Settings › Personal Flow › Microphone."
            case .sessionFailed(let detail): return "Could not start the audio session. \(detail)"
            case .engineFailed(let detail): return "Could not start recording. \(detail)"
            case .formatUnavailable(let detail): return "The microphone did not become ready. \(detail)"
            case .notRecording: return "Nothing was being recorded."
            }
        }

        /// docs/CONTRACTS.md error taxonomy.
        public var code: String {
            switch self {
            case .microphoneDenied: return "microphone_denied"
            default: return "asr_failure"
            }
        }
    }

    /// What the daemon wants, verbatim — see `DictationAudioFormat`.
    public nonisolated static var targetSampleRate: Double { DictationAudioFormat.sampleRate }

    /// How the audio session is configured. The app and the keyboard want different things
    /// from the same recorder, and the difference is not cosmetic.
    public struct SessionPolicy: Sendable {
        public let category: AVAudioSession.Category
        public let mode: AVAudioSession.Mode
        public let options: AVAudioSession.CategoryOptions

        /// The container app: it may also play, and it keeps the engine warm across a whole
        /// session, so routing to the speaker and allowing a Bluetooth headset is right.
        public static let app = SessionPolicy(
            category: .playAndRecord, mode: .measurement,
            options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers]
        )

        /// The keyboard: duck whatever is playing, capture, and get out of the way.
        ///
        /// `.duckOthers` rather than the obvious `.record` category, and the difference is
        /// the whole point. `.record` **stops** other audio: dictating a reply while a
        /// podcast is playing would kill the podcast, and it would not come back on its
        /// own. Ducking lowers it for the few seconds he is speaking and `setActive(false,
        /// .notifyOthersOnDeactivation)` brings it straight back. Not `.mixWithOthers`
        /// either — audio at full volume out of the speaker is audio going back into the
        /// microphone, and the Mac would be asked to transcribe both. (`.duckOthers`
        /// implies `.mixWithOthers`; the distinction being drawn is against mixing at FULL
        /// volume, which is what `.mixWithOthers` alone would give.)
        ///
        /// The engine is stopped and the session deactivated after every dictation, so the
        /// orange microphone indicator is lit exactly while he is speaking, and not for the
        /// whole time the keyboard happens to be on screen.
        public static let keyboard = SessionPolicy(
            category: .playAndRecord, mode: .measurement,
            options: [.allowBluetoothHFP, .defaultToSpeaker, .duckOthers]
        )

        public init(
            category: AVAudioSession.Category,
            mode: AVAudioSession.Mode,
            options: AVAudioSession.CategoryOptions
        ) {
            self.category = category
            self.mode = mode
            self.options = options
        }
    }

    private let engine = AVAudioEngine()
    private let policy: SessionPolicy
    private var writer: RecordingWriter?
    private var tapInstalled = false

    public private(set) var isEngineRunning = false
    public private(set) var isRecording = false

    /// What the hardware says, not what we last set. An audio interruption (a call, Siri,
    /// another app taking the mic) stops the engine without telling `isEngineRunning`.
    public var isEngineLive: Bool { isEngineRunning && engine.isRunning }

    /// Loudest sample (0...1) in the last finished recording. Near zero means the mic
    /// delivered silence, and nothing should be sent to a transcriber (which would invent
    /// text from a vocabulary prompt rather than return nothing).
    public private(set) var lastRecordingPeak: Float = 0

    private var installedFormat: (rate: Double, channels: AVAudioChannelCount)?

    /// Rebuilds the tap if the input route changed since it was installed (AirPods,
    /// another app's audio session, a call). A stale tap records perfect silence.
    public func refreshTapIfRouteChanged() {
        guard isEngineLive, !isRecording, let installed = installedFormat else { return }
        let now = engine.inputNode.inputFormat(forBus: 0)
        if now.sampleRate != installed.rate || now.channelCount != installed.channels {
            handleRouteChange()
        }
    }

    /// Brings a stopped engine back. Safe to call when it is already live.
    public func restartEngineIfNeeded() throws {
        if isEngineLive { return }
        if isEngineRunning || tapInstalled {
            stopEngine(deactivateSession: false)
        }
        try startEngine()
    }

    public init(policy: SessionPolicy = .app) {
        self.policy = policy
    }

    /// The name of the input the microphone is actually coming from — "iPhone Microphone",
    /// "AirPods Pro". Shown while recording so "is it hearing me, and through what?" is
    /// answerable without guessing.
    public var inputRouteName: String? {
        AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName
    }

    // MARK: - Permission

    public static func microphoneStatus() -> AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    @discardableResult
    public static func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    // MARK: - Engine

    /// Starts the audio session and the engine.
    ///
    /// In the **app**, this must be called while it is in the foreground: iOS will not let a
    /// suspended or background-launched app begin an audio session. That limitation is real
    /// and still shapes `SessionHost`.
    ///
    /// It is **not** why Phase 3 made the keyboard go through the app — that was a separate
    /// claim, "a keyboard extension cannot record", which was never tested and is false. A
    /// keyboard extension with Full Access starts a session here directly, in response to a
    /// tap, which is a foreground event by definition.
    public func startEngine() throws {
        guard !isEngineRunning else { return }
        guard Self.microphoneStatus() == .granted else { throw RecorderError.microphoneDenied }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(policy.category, mode: policy.mode, options: policy.options)
            try session.setActive(true)
        } catch {
            throw RecorderError.sessionFailed(error.localizedDescription)
        }

        do {
            try installTap()
            engine.prepare()
            try engine.start()
        } catch {
            removeTap()
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
            throw RecorderError.engineFailed(error.localizedDescription)
        }
        isEngineRunning = true
    }

    public func stopEngine(deactivateSession: Bool = true) {
        guard isEngineRunning || tapInstalled else { return }
        finishWriter()
        removeTap()
        engine.stop()
        isEngineRunning = false
        isRecording = false
        if deactivateSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    /// On real hardware (never in the simulator) `inputFormat(forBus:)` can report
    /// 0 channels / 0 Hz for a moment after the session activates, while the route settles.
    /// Calling `installTap` with that format raises an **Objective-C exception**, which
    /// `try`/`catch` cannot stop and which kills the app instantly with no log line. So the
    /// format is validated before `installTap` is ever reached, and a brief retry beats a
    /// crash. (First hit on real hardware 2026-08-05, Phase 0B.)
    private func installTap() throws {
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

        removeTap()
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
            writerBox.current?.append(buffer)
        }
        tapInstalled = true
        installedFormat = (format.sampleRate, format.channelCount)
    }

    /// Holds the writer for the realtime thread. A plain property on this @MainActor class
    /// could not be read from an audio tap without either an isolation trap or an unchecked
    /// escape hatch; a small locked box is the honest version of the same thing.
    private let writerBox = WriterBox()

    private func removeTap() {
        guard tapInstalled else { return }
        engine.inputNode.removeTap(onBus: 0)
        tapInstalled = false
    }

    /// The audio route changed — AirPods connected, a headset was unplugged, the phone was
    /// put on a car's Bluetooth.
    ///
    /// A tap is installed with one specific input format, and the new route very often has
    /// a different one. Left alone, the engine either stops or feeds the tap buffers it
    /// cannot convert, and the symptom is a dictation that records perfect silence. So the
    /// tap is rebuilt against the new format. Mid-recording it deliberately is not: the
    /// file already holds audio at the old rate, and splicing a different rate into it
    /// would produce a chipmunk halfway through a sentence. The recording is ended instead,
    /// and the caller is told, which is the honest outcome.
    @discardableResult
    public func handleRouteChange() -> Bool {
        guard isEngineRunning else { return false }
        guard !isRecording else { return false }
        let newFormat = engine.inputNode.inputFormat(forBus: 0)
        guard newFormat.sampleRate > 0 else { return false }

        engine.stop()
        do {
            try installTap()
            engine.prepare()
            try engine.start()
            return true
        } catch {
            removeTap()
            isEngineRunning = false
            return false
        }
    }

    // MARK: - Recording

    /// Opens `url` and starts writing to it. The engine must already be running; a caller
    /// that has not started it gets an honest error rather than a silent empty file.
    public func beginRecording(to url: URL, onPCM16Chunk: (@Sendable (Data) -> Void)? = nil) throws {
        guard isEngineRunning else { throw RecorderError.engineFailed("The audio engine is not running.") }
        finishWriter()

        let sourceFormat = engine.inputNode.inputFormat(forBus: 0)
        do {
            let writer = try RecordingWriter(url: url, sourceFormat: sourceFormat, onPCM16Chunk: onPCM16Chunk)
            self.writer = writer
            writerBox.current = writer
            isRecording = true
        } catch {
            throw RecorderError.engineFailed(error.localizedDescription)
        }
    }

    /// Closes the file and reports how much audio it holds. Returns `nil` when nothing was
    /// being recorded — the caller must treat that as a failure, never as silence.
    @discardableResult
    public func finishRecording() -> (url: URL, seconds: Double)? {
        guard let writer, isRecording else { return nil }
        isRecording = false
        // Detach the tap from the writer BEFORE closing it. The other order leaves the
        // realtime thread still handing buffers to a writer that has already been marked
        // closed, and those buffers are dropped — up to one buffer period (~85 ms) of the
        // end of the sentence. Found by the Phase 3 review.
        writerBox.current = nil
        let summary = writer.close()
        lastRecordingPeak = writer.maxPeak
        self.writer = nil
        return summary
    }

    /// Throws the recording away — the file is deleted, not left half-written for someone
    /// to find and upload later.
    public func cancelRecording() {
        guard let writer else { return }
        isRecording = false
        writerBox.current = nil
        let summary = writer.close()
        self.writer = nil
        try? FileManager.default.removeItem(at: summary.url)
    }

    /// Seconds captured so far in the current recording, for the live timer.
    public var recordedSeconds: Double { writer?.seconds ?? 0 }

    /// A crude 0…1 level for the waveform, so "is it hearing me?" is answerable at a glance.
    public var inputLevel: Float { writer?.level ?? 0 }

    private func finishWriter() {
        guard let writer else { return }
        writerBox.current = nil
        _ = writer.close()
        self.writer = nil
    }
}

/// A lock-guarded slot the audio tap can read without touching main-actor state.
private final class WriterBox: @unchecked Sendable {
    private let lock = NSLock()
    private var writer: RecordingWriter?

    var current: RecordingWriter? {
        get { lock.withLock { writer } }
        set { lock.withLock { writer = newValue } }
    }
}

// MARK: - Writer

/// Converts realtime buffers to 16 kHz mono PCM16 and writes them to a WAV.
///
/// Deliberately not an actor: an actor hop is not allowed inside an audio tap. Buffers are
/// copied on the realtime thread (cheap, no locks held across IO) and converted plus
/// written on a private serial queue, so disk latency can never stall Core Audio.
private final class RecordingWriter: @unchecked Sendable {

    private let queue = DispatchQueue(label: "com.anthony.personalflow.recording-writer", qos: .userInitiated)
    private let lock = NSLock()
    private let file: AVAudioFile
    private let converter: AVAudioConverter
    private let targetFormat: AVAudioFormat
    private let sourceFormat: AVAudioFormat
    private let url: URL
    private let onPCM16Chunk: (@Sendable (Data) -> Void)?

    private var framesWritten: AVAudioFramePosition = 0
    private var currentLevel: Float = 0
    private var peakSeen: Float = 0
    private var closed = false

    init(url: URL, sourceFormat: AVAudioFormat, onPCM16Chunk: (@Sendable (Data) -> Void)? = nil) throws {
        guard let targetFormat = DictationAudioFormat.processingFormat() else {
            throw DictationRecorder.RecorderError.formatUnavailable("could not build the 16 kHz mono target format")
        }
        guard let converter = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
            throw DictationRecorder.RecorderError.formatUnavailable(
                "no conversion from \(sourceFormat.sampleRate) Hz / \(sourceFormat.channelCount) ch to 16 kHz mono"
            )
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        // The settings decide what lands on disk; commonFormat decides what `write` accepts.
        // Both are Int16 mono 16 kHz, so no second conversion happens inside AVAudioFile.
        self.file = try AVAudioFile(
            forWriting: url,
            settings: DictationAudioFormat.fileSettings,
            commonFormat: .pcmFormatInt16,
            interleaved: false
        )
        self.converter = converter
        self.targetFormat = targetFormat
        self.sourceFormat = sourceFormat
        self.url = url
        self.onPCM16Chunk = onPCM16Chunk
    }

    var seconds: Double {
        lock.withLock { Double(framesWritten) / DictationRecorder.targetSampleRate }
    }

    var level: Float {
        lock.withLock { currentLevel }
    }

    var maxPeak: Float {
        lock.withLock { peakSeen }
    }

    /// Called on the realtime audio thread.
    func append(_ buffer: AVAudioPCMBuffer) {
        guard let copy = buffer.deepCopy() else { return }
        if let channel = copy.floatChannelData?[0] {
            var peak: Float = 0
            for index in 0..<Int(copy.frameLength) { peak = max(peak, abs(channel[index])) }
            lock.withLock { currentLevel = peak; peakSeen = max(peakSeen, peak) }
        }
        queue.async { [weak self] in self?.convertAndWrite(copy) }
    }

    private func convertAndWrite(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        let isClosed = closed
        lock.unlock()
        guard !isClosed else { return }

        let ratio = targetFormat.sampleRate / sourceFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard capacity > 0,
              let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity)
        else { return }

        var consumed = false
        var conversionError: NSError?
        // The input block is called until the converter has what it needs. Handing the same
        // buffer twice would duplicate audio, so the second call reports "no data" — that
        // is what `consumed` is for.
        let status = converter.convert(to: output, error: &conversionError) { _, outStatus in
            if consumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            outStatus.pointee = .haveData
            return buffer
        }

        guard status != .error, conversionError == nil, output.frameLength > 0 else { return }
        do {
            try file.write(from: output)
            lock.withLock { framesWritten += AVAudioFramePosition(output.frameLength) }
            if let onPCM16Chunk, output.frameLength > 0, let ptr = output.int16ChannelData?[0] {
                let pcmData = Data(bytes: ptr, count: Int(output.frameLength) * MemoryLayout<Int16>.size)
                onPCM16Chunk(pcmData)
            }
        } catch {
            // Disk full, or the file went away. Nothing useful can be done from the audio
            // path; the caller finds out because the finished recording is short or empty,
            // and an empty recording is refused by the spool rather than uploaded.
        }
    }

    /// Blocks until every queued buffer has been written, so the file on disk really does
    /// contain everything he said. Anything less would silently clip the end of a dictation.
    func close() -> (url: URL, seconds: Double) {
        queue.sync {}
        lock.withLock { closed = true }
        queue.sync {}
        return (url, seconds)
    }
}

private extension AVAudioPCMBuffer {
    /// The tap's buffer is only valid for the duration of the callback, so anything handed
    /// to another queue has to be a copy. Without this the writer would be reading memory
    /// Core Audio has already reused — which is silent corruption, not a crash.
    func deepCopy() -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameLength) else { return nil }
        copy.frameLength = frameLength
        let channels = Int(format.channelCount)
        if let source = floatChannelData, let destination = copy.floatChannelData {
            for channel in 0..<channels {
                destination[channel].update(from: source[channel], count: Int(frameLength))
            }
            return copy
        }
        if let source = int16ChannelData, let destination = copy.int16ChannelData {
            for channel in 0..<channels {
                destination[channel].update(from: source[channel], count: Int(frameLength))
            }
            return copy
        }
        return nil
    }
}
#endif
