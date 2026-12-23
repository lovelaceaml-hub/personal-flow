import AVFoundation

/// Converts realtime buffers to 16 kHz mono PCM16 and writes them to a WAV.
///
/// Deliberately not an actor: an actor hop is not allowed inside an audio tap. Buffers are
/// copied on the realtime thread (cheap, no locks held across IO) and converted plus
/// written on a private serial queue, so disk latency can never stall Core Audio.
///
/// The converter follows the format of each buffer, so a new input (AirPods in or out) continues
/// the same file. A buffer that fails is skipped and noted; the audio around it is still written.
final class RecordingWriter: @unchecked Sendable {
    typealias MakeConverter = @Sendable (_ from: AVAudioFormat, _ to: AVAudioFormat) -> AVAudioConverter?

    enum WriterError: LocalizedError {
        case format
        var errorDescription: String? { "The recording format is unavailable." }
    }

    private let queue = DispatchQueue(label: "com.anthony.personalflow.recording-writer", qos: .userInitiated)
    private let lock = NSLock()
    private let targetFormat: AVAudioFormat
    private let makeConverter: MakeConverter
    private let onPCM16Chunk: (@Sendable (Data) -> Void)?

    // Used only on `queue`.
    private var file: AVAudioFile?
    private var url: URL
    private var converter: AVAudioConverter?

    // Guarded by `lock`.
    private var frames: AVAudioFramePosition = 0
    private var peak: Float = 0
    private var recentPeak: Float = 0
    private var complete = true

    // This owns a deep copy. The tap never mutates it after handing it to the serial queue.
    private struct OwnedBuffer: @unchecked Sendable {
        let audio: AVAudioPCMBuffer
    }

    init(
        url: URL,
        onPCM16Chunk: (@Sendable (Data) -> Void)? = nil,
        makeConverter: @escaping MakeConverter = { AVAudioConverter(from: $0, to: $1) }
    ) throws {
        guard let targetFormat = DictationAudioFormat.processingFormat() else { throw WriterError.format }
        self.targetFormat = targetFormat
        self.makeConverter = makeConverter
        self.onPCM16Chunk = onPCM16Chunk
        self.url = url
        file = try Self.openFile(url)
    }

    private static func openFile(_ url: URL) throws -> AVAudioFile {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The settings decide what lands on disk; commonFormat decides what `write` accepts.
        // Both are Int16 mono 16 kHz, so no second conversion happens inside AVAudioFile.
        return try AVAudioFile(forWriting: url, settings: DictationAudioFormat.fileSettings,
                               commonFormat: .pcmFormatInt16, interleaved: false)
    }

    /// Audio written to the current file so far.
    var seconds: Double { lock.withLock { Double(frames) / DictationAudioFormat.sampleRate } }

    /// The loudest sample since the last call, for a level meter.
    func takeLevel() -> Float {
        lock.withLock {
            defer { recentPeak = 0 }
            return recentPeak
        }
    }

    /// Called on the realtime audio thread.
    func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        guard let copy = buffer.deepCopy() else { return markIncomplete() }
        let owned = OwnedBuffer(audio: copy)
        queue.async { [weak self] in self?.convertAndWrite(owned.audio) }
    }

    private func markIncomplete() { lock.withLock { complete = false } }

    private func convertAndWrite(_ buffer: AVAudioPCMBuffer) {
        guard let file else { return }
        if converter?.inputFormat != buffer.format { converter = makeConverter(buffer.format, targetFormat) }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        guard let converter,
              let output = AVAudioPCMBuffer(pcmFormat: targetFormat,
                                            frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64)
        else { return markIncomplete() }

        // The input block is called until the converter has what it needs. Handing the same
        // buffer twice would duplicate audio, so the second call reports "no data".
        let source = SingleBufferSource(buffer)
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, outStatus in source.next(outStatus) }
        guard status != .error, conversionError == nil else { return markIncomplete() }
        guard output.frameLength > 0, let samples = output.int16ChannelData?[0] else { return }
        do {
            try file.write(from: output)
        } catch {
            return markIncomplete()
        }
        var loudest: Float = 0
        for index in 0..<Int(output.frameLength) { loudest = max(loudest, abs(Float(samples[index]))) }
        loudest /= 32_768
        lock.withLock {
            frames += AVAudioFramePosition(output.frameLength)
            peak = max(peak, loudest)
            recentPeak = max(recentPeak, loudest)
        }
        onPCM16Chunk?(Data(bytes: samples, count: Int(output.frameLength) * MemoryLayout<Int16>.size))
    }

    /// Finishes the current file and continues in `next` without missing a sample. If `next` cannot
    /// be opened, recording stays in the current file.
    func rotate(to next: URL) throws -> CapturedAudio {
        try queue.sync {
            let nextFile = try Self.openFile(next)
            let finished = closeFile()
            file = nextFile
            url = next
            lock.withLock { (frames, peak, complete) = (0, 0, true) }
            return finished
        }
    }

    /// Blocks until every queued buffer has been written, so the file on disk really does
    /// contain everything he said. Anything less would silently clip the end of a dictation.
    func close() -> CapturedAudio {
        // WriterBox has already detached and finished enqueuing the last tap.
        queue.sync { closeFile() }
    }

    private func closeFile() -> CapturedAudio {
        if #available(macOS 15, *) { file?.close() }
        file = nil
        return lock.withLock {
            CapturedAudio(url: url, seconds: Double(frames) / DictationAudioFormat.sampleRate, peak: peak, complete: complete)
        }
    }

    /// Used only inside the one synchronous `convert` call that created it.
    private final class SingleBufferSource: @unchecked Sendable {
        private var buffer: AVAudioPCMBuffer?
        init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            defer { buffer = nil }
            status.pointee = buffer == nil ? .noDataNow : .haveData
            return buffer
        }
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
