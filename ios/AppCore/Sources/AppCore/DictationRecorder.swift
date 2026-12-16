#if os(iOS)
import AVFoundation
import Foundation

/// Records in-app voice notes and converts microphone input to 16 kHz PCM WAV.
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

    /// Sample rate used for transcription.
    nonisolated static var targetSampleRate: Double { DictationAudioFormat.sampleRate }

    private let engine = AVAudioEngine()
    private var writer: RecordingWriter?
    private var tapInstalled = false

    private var isEngineRunning = false
    private var isRecording = false

    /// What the hardware says, not what we last set. An audio interruption (a call, Siri,
    /// another app taking the mic) stops the engine without telling `isEngineRunning`.
    private var isEngineLive: Bool { isEngineRunning && engine.isRunning }

    /// Loudest sample (0...1) in the last finished recording. Near zero means the mic
    /// delivered silence, and nothing should be sent to a transcriber (which would invent
    /// text from a vocabulary prompt rather than return nothing).
    private(set) var lastRecordingPeak: Float = 0

    private var installedFormat: (rate: Double, channels: AVAudioChannelCount)?

    /// Rebuilds a stale tap after the input format changes. During a recording, keep the
    /// existing format so a single WAV never contains audio captured at different rates.
    func refreshTapIfRouteChanged() {
        guard isEngineLive, !isRecording, let installed = installedFormat else { return }
        let format = engine.inputNode.inputFormat(forBus: 0)
        guard format.sampleRate > 0,
              format.sampleRate != installed.rate || format.channelCount != installed.channels else { return }

        engine.stop()
        do {
            try installTap()
            engine.prepare()
            try engine.start()
        } catch {
            removeTap()
            isEngineRunning = false
        }
    }

    /// Brings a stopped engine back. Safe to call when it is already live.
    func restartEngineIfNeeded() throws {
        if isEngineLive { return }
        if isEngineRunning || tapInstalled {
            stopEngine(deactivateSession: false)
        }
        try startEngine()
    }

    // MARK: - Permission

    static func microphoneStatus() -> AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    @discardableResult
    static func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    // MARK: - Engine

    /// Starts the app's audio session and installs its recording tap.
    private func startEngine() throws {
        guard !isEngineRunning else { return }
        guard Self.microphoneStatus() == .granted else { throw RecorderError.microphoneDenied }

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement,
                                    options: [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker, .mixWithOthers])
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

    func stopEngine(deactivateSession: Bool = true) {
        if isEngineRunning || tapInstalled {
            finishWriter()
            removeTap()
            engine.stop()
            isEngineRunning = false
            isRecording = false
        }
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
            writerBox.append(buffer)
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

    // MARK: - Recording

    /// Opens `url` and starts writing to it. The engine must already be running; a caller
    /// that has not started it gets an honest error rather than a silent empty file.
    func beginRecording(to url: URL, onPCM16Chunk: (@Sendable (Data) -> Void)? = nil) throws {
        guard isEngineRunning else { throw RecorderError.engineFailed("The audio engine is not running.") }
        finishWriter()

        let sourceFormat = engine.inputNode.inputFormat(forBus: 0)
        do {
            let writer = try RecordingWriter(url: url, sourceFormat: sourceFormat, onPCM16Chunk: onPCM16Chunk)
            self.writer = writer
            writerBox.set(writer)
            isRecording = true
        } catch {
            throw RecorderError.engineFailed(error.localizedDescription)
        }
    }

    /// Closes the file and reports how much audio it holds. Returns `nil` when nothing was
    /// being recorded — the caller must treat that as a failure, never as silence.
    @discardableResult
    func finishRecording() -> (url: URL, seconds: Double, complete: Bool)? {
        guard let writer, isRecording else { return nil }
        isRecording = false
        // Detach the tap from the writer BEFORE closing it. The other order leaves the
        // realtime thread still handing buffers to a writer that has already been marked
        // closed, and those buffers are dropped — up to one buffer period (~85 ms) of the
        // end of the sentence. Found by the Phase 3 review.
        writerBox.set(nil)
        let summary = writer.close()
        lastRecordingPeak = writer.maxPeak
        self.writer = nil
        return summary
    }

    /// Throws the recording away — the file is deleted, not left half-written for someone
    /// to find and upload later.
    func cancelRecording() {
        guard let writer else { return }
        isRecording = false
        writerBox.set(nil)
        let summary = writer.close()
        self.writer = nil
        try? FileManager.default.removeItem(at: summary.url)
    }

    private func finishWriter() {
        guard let writer else { return }
        writerBox.set(nil)
        _ = writer.close()
        self.writer = nil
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

// MARK: - Writer

/// Converts realtime buffers to 16 kHz mono PCM16 and writes them to a WAV.
///
/// Deliberately not an actor: an actor hop is not allowed inside an audio tap. Buffers are
/// copied on the realtime thread (cheap, no locks held across IO) and converted plus
/// written on a private serial queue, so disk latency can never stall Core Audio.
final class RecordingWriter: @unchecked Sendable {

    private let queue = DispatchQueue(label: "app.personalflow.pff13dffad81c8.recording-writer", qos: .userInitiated)
    private let lock = NSLock()
    private let file: AVAudioFile
    private let converter: AVAudioConverter
    private let targetFormat: AVAudioFormat
    private let sourceFormat: AVAudioFormat
    private let url: URL
    private let onPCM16Chunk: (@Sendable (Data) -> Void)?

    private var framesWritten: AVAudioFramePosition = 0
    private var peakSeen: Float = 0
    private var failed = false

    // This owns a deep copy. The tap never mutates it after handing it to the serial queue.
    private struct OwnedBuffer: @unchecked Sendable {
        let audio: AVAudioPCMBuffer
    }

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

    var maxPeak: Float {
        lock.withLock { peakSeen }
    }

    /// Called on the realtime audio thread.
    func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        guard buffer.format.sampleRate == sourceFormat.sampleRate,
              buffer.format.channelCount == sourceFormat.channelCount,
              buffer.format.commonFormat == sourceFormat.commonFormat,
              buffer.format.isInterleaved == sourceFormat.isInterleaved,
              let copy = buffer.deepCopy() else {
            lock.withLock { failed = true }
            return
        }
        let owned = OwnedBuffer(audio: copy)
        queue.async { [weak self] in self?.convertAndWrite(owned.audio) }
    }

    private func convertAndWrite(_ buffer: AVAudioPCMBuffer) {
        guard !lock.withLock({ failed }) else { return }

        let ratio = targetFormat.sampleRate / sourceFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard capacity > 0,
              let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity)
        else {
            lock.withLock { failed = true }
            return
        }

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

        guard status != .error, conversionError == nil else {
            lock.withLock { failed = true }
            return
        }
        guard output.frameLength > 0, let ptr = output.int16ChannelData?[0] else { return }
        do {
            try file.write(from: output)
            var peak: Float = 0
            for index in 0..<Int(output.frameLength) { peak = max(peak, abs(Float(ptr[index]))) }
            lock.withLock {
                framesWritten += AVAudioFramePosition(output.frameLength)
                peakSeen = max(peakSeen, peak / 32_768)
            }
            if let onPCM16Chunk {
                let pcmData = Data(bytes: ptr, count: Int(output.frameLength) * MemoryLayout<Int16>.size)
                onPCM16Chunk(pcmData)
            }
        } catch {
            lock.withLock { failed = true }
        }
    }

    /// Blocks until every queued buffer has been written, so the file on disk really does
    /// contain everything he said. Anything less would silently clip the end of a dictation.
    func close() -> (url: URL, seconds: Double, complete: Bool) {
        // WriterBox has already detached and finished enqueuing the last tap.
        queue.sync { file.close() }
        return (url, seconds, lock.withLock { !failed })
    }
}

private extension AVAudioPCMBuffer {
    /// The tap's buffer is only valid for the duration of the callback, so anything handed
    /// to another queue has to be a copy. Without this the writer would be reading memory
    /// Core Audio has already reused — which is silent corruption, not a crash.
    func deepCopy() -> AVAudioPCMBuffer? {
        guard let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameLength) else { return nil }
        copy.frameLength = frameLength
        // Interleaved stereo has one buffer holding both channels. Planar stereo has two.
        let sources = UnsafeMutableAudioBufferListPointer(mutableAudioBufferList)
        let destinations = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        guard sources.count == destinations.count else { return nil }
        for index in sources.indices {
            let bytes = Int(sources[index].mDataByteSize)
            guard bytes == Int(destinations[index].mDataByteSize),
                  let source = sources[index].mData, let destination = destinations[index].mData else { return nil }
            destination.copyMemory(from: source, byteCount: bytes)
        }
        return copy
    }
}
#endif
