import Foundation
import Testing
@testable import PersonalFlowContracts

// Live, paid, network test. Skipped unless PF_LIVE_DEEPGRAM_KEY is set.
// Feeds a synthetic TTS recording to DeepgramRealtimeStreamer in 100 ms chunks,
// the way the keyboard's audio tap does, and reports word error rate per variant.
// Never prints the key. Prints only word-count statistics and short excerpts of
// synthetic TTS text.

private enum LiveDeepgramEnv {
    static var key: String? {
        let raw = ProcessInfo.processInfo.environment["PF_LIVE_DEEPGRAM_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let raw, !raw.isEmpty else { return nil }
        return raw
    }

    static var enabled: Bool { key != nil }

    static var wavPath: String {
        ProcessInfo.processInfo.environment["PF_LIVE_WAV"] ?? "/private/tmp/pf-tts.wav"
    }

    static var referencePath: String {
        ProcessInfo.processInfo.environment["PF_LIVE_REFERENCE_TXT"] ?? "/private/tmp/pf-tts.txt"
    }
}

private enum LiveVariant: String, CustomStringConvertible, Sendable {
    case clean = "a-clean-realtime"
    case bursts = "b-bursts-2s-stall-catchup"
    case drop10 = "c-drop-10pct-chunks"

    var description: String { rawValue }
}

private struct LiveReport {
    let variant: LiveVariant
    let wer: Double
    let substitutions: Int
    let deletions: Int
    let insertions: Int
    let referenceWords: Int
    let hypothesisWords: Int
    let quartileErrorRates: [Double]
    let chunksSent: Int
    let chunksDropped: Int
    let partialCallbacks: Int
    let wallSeconds: Double
    let finishError: String?
    let hypothesisHead: String
    let hypothesisTail: String
}

/// Thread-safe sink for partial-transcript callbacks (called from the streamer's actor).
private final class PartialLog: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var last = ""

    func record(_ text: String) {
        lock.lock()
        count += 1
        last = text
        lock.unlock()
    }

    var snapshot: (count: Int, last: String) {
        lock.lock()
        defer { lock.unlock() }
        return (count, last)
    }
}

/// Deterministic RNG so the dropped-chunk pattern is reproducible.
private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private enum LiveTestError: Error {
    case badWAV(String)
}

/// Extracts the raw PCM16 payload from a RIFF/WAVE file, validating the format.
private func pcm16FromWAV(_ data: Data) throws -> Data {
    let bytes = [UInt8](data)
    func ascii(_ range: Range<Int>) -> String {
        String(bytes: bytes[range], encoding: .ascii) ?? ""
    }
    guard bytes.count > 12, ascii(0..<4) == "RIFF", ascii(8..<12) == "WAVE" else {
        throw LiveTestError.badWAV("not a RIFF/WAVE file")
    }
    var offset = 12
    var sawFormat = false
    while offset + 8 <= bytes.count {
        let id = ascii(offset..<offset + 4)
        let size = Int(bytes[offset + 4]) | Int(bytes[offset + 5]) << 8
            | Int(bytes[offset + 6]) << 16 | Int(bytes[offset + 7]) << 24
        let body = offset + 8
        if id == "fmt " {
            let format = Int(bytes[body]) | Int(bytes[body + 1]) << 8
            let channels = Int(bytes[body + 2]) | Int(bytes[body + 3]) << 8
            let rate = Int(bytes[body + 4]) | Int(bytes[body + 5]) << 8
                | Int(bytes[body + 6]) << 16 | Int(bytes[body + 7]) << 24
            let bits = Int(bytes[body + 14]) | Int(bytes[body + 15]) << 8
            guard format == 1, channels == 1, rate == 16_000, bits == 16 else {
                throw LiveTestError.badWAV("expected PCM16 mono 16 kHz")
            }
            sawFormat = true
        } else if id == "data" {
            guard sawFormat else { throw LiveTestError.badWAV("data before fmt") }
            let end = min(bytes.count, body + size)
            return Data(bytes[body..<end])
        }
        offset = body + size + (size % 2)
    }
    throw LiveTestError.badWAV("no data chunk")
}

private func normalizedWords(_ text: String) -> [String] {
    let lowered = text.lowercased()
    let scalars = lowered.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
    return String(scalars).split(whereSeparator: { $0.isWhitespace }).map(String.init)
}

/// Levenshtein alignment over words. Returns per-reference-word error flags so
/// late-stream degradation can be measured by quartile.
private func align(reference ref: [String], hypothesis hyp: [String])
    -> (subs: Int, dels: Int, ins: Int, refErrors: [Bool]) {
    let n = ref.count
    let m = hyp.count
    var d = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
    for i in 0...n { d[i][0] = i }
    for j in 0...m { d[0][j] = j }
    if n > 0, m > 0 {
        for i in 1...n {
            for j in 1...m {
                let cost = ref[i - 1] == hyp[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j - 1] + cost, d[i - 1][j] + 1, d[i][j - 1] + 1)
            }
        }
    }
    var i = n
    var j = m
    var subs = 0
    var dels = 0
    var ins = 0
    var refErrors = Array(repeating: false, count: n)
    while i > 0 || j > 0 {
        if i > 0, j > 0, ref[i - 1] == hyp[j - 1], d[i][j] == d[i - 1][j - 1] {
            i -= 1
            j -= 1
        } else if i > 0, j > 0, d[i][j] == d[i - 1][j - 1] + 1 {
            subs += 1
            refErrors[i - 1] = true
            i -= 1
            j -= 1
        } else if i > 0, d[i][j] == d[i - 1][j] + 1 {
            dels += 1
            refErrors[i - 1] = true
            i -= 1
        } else {
            ins += 1
            j -= 1
        }
    }
    return (subs, dels, ins, refErrors)
}

private func runLiveVariant(_ variant: LiveVariant) async throws -> LiveReport {
    guard let key = LiveDeepgramEnv.key else {
        throw LiveTestError.badWAV("PF_LIVE_DEEPGRAM_KEY not set")
    }
    let pcm = try pcm16FromWAV(Data(contentsOf: URL(fileURLWithPath: LiveDeepgramEnv.wavPath)))
    let referenceText = try String(contentsOfFile: LiveDeepgramEnv.referencePath, encoding: .utf8)

    let chunkBytes = 1600 * 2 // 1600 samples, 16-bit mono: 100 ms
    var chunks: [Data] = stride(from: 0, to: pcm.count, by: chunkBytes).map {
        Data(pcm[$0..<min($0 + chunkBytes, pcm.count)])
    }
    var dropped = 0
    if variant == .drop10 {
        var rng = SplitMix64(state: 42)
        var kept: [Data] = []
        kept.reserveCapacity(chunks.count)
        for chunk in chunks {
            if Double.random(in: 0..<1, using: &rng) < 0.10 {
                dropped += 1
            } else {
                kept.append(chunk)
            }
        }
        chunks = kept
    }

    let partials = PartialLog()
    let streamer = DeepgramRealtimeStreamer(
        apiKey: key,
        model: "nova-3",
        vocabularyHint: "",
        onPartialTranscript: { partials.record($0) }
    )

    let started = ContinuousClock.now
    await streamer.start()

    for (index, chunk) in chunks.enumerated() {
        let slot = index % 100
        if variant == .bursts {
            // Each 100-chunk block (10 s of audio): 80 chunks paced in real time, then a
            // 2 s stall during which the last 20 chunks (2 s of audio) are held back and
            // then delivered in one burst with no pacing.
            if slot == 80 {
                try await Task.sleep(nanoseconds: 2_000_000_000)
            }
            streamer.enqueuePCM16_16kHz(chunk)
            if slot < 80 || slot == 99 {
                try await Task.sleep(nanoseconds: slot < 80 ? 100_000_000 : 0)
            }
            continue
        }
        streamer.enqueuePCM16_16kHz(chunk)
        try await Task.sleep(nanoseconds: 100_000_000)
    }

    var finishError: String?
    var resultText = ""
    do {
        let result = try await streamer.finish(timeoutSeconds: 8.0)
        resultText = result.text
    } catch let error as CloudError {
        finishError = "\(error.code): \(error.message)"
    } catch {
        finishError = "\(type(of: error))"
    }
    let wall = Double((ContinuousClock.now - started).components.seconds)

    let refWords = normalizedWords(referenceText)
    let hypWords = normalizedWords(resultText)
    let aligned = align(reference: refWords, hypothesis: hypWords)
    let errors = aligned.subs + aligned.dels + aligned.ins
    let wer = refWords.isEmpty ? 1.0 : Double(errors) / Double(refWords.count)

    var quartileTotals = [0, 0, 0, 0]
    var quartileErrors = [0, 0, 0, 0]
    for (idx, isError) in aligned.refErrors.enumerated() {
        let q = min(3, idx * 4 / max(1, refWords.count))
        quartileTotals[q] += 1
        if isError { quartileErrors[q] += 1 }
    }
    let quartileRates = (0..<4).map { q in
        quartileTotals[q] == 0 ? 0 : Double(quartileErrors[q]) / Double(quartileTotals[q])
    }

    let partialSnapshot = partials.snapshot
    _ = partialSnapshot.last

    return LiveReport(
        variant: variant,
        wer: wer,
        substitutions: aligned.subs,
        deletions: aligned.dels,
        insertions: aligned.ins,
        referenceWords: refWords.count,
        hypothesisWords: hypWords.count,
        quartileErrorRates: quartileRates,
        chunksSent: chunks.count,
        chunksDropped: dropped,
        partialCallbacks: partialSnapshot.count,
        wallSeconds: wall,
        finishError: finishError,
        hypothesisHead: String(resultText.prefix(120)),
        hypothesisTail: String(resultText.suffix(120))
    )
}

private func emit(_ report: LiveReport) {
    let quartiles = report.quartileErrorRates.map { String(format: "%.3f", $0) }.joined(separator: " ")
    print("""
    LIVE_DG variant=\(report.variant) wer=\(String(format: "%.4f", report.wer)) \
    subs=\(report.substitutions) dels=\(report.deletions) ins=\(report.insertions) \
    refWords=\(report.referenceWords) hypWords=\(report.hypothesisWords) \
    quartileErrorRates=[\(quartiles)] chunksSent=\(report.chunksSent) \
    chunksDropped=\(report.chunksDropped) partialCallbacks=\(report.partialCallbacks) \
    wallSeconds=\(Int(report.wallSeconds)) finishError=\(report.finishError ?? "none")
    LIVE_DG variant=\(report.variant) head="\(report.hypothesisHead)"
    LIVE_DG variant=\(report.variant) tail="\(report.hypothesisTail)"
    """)
}

@Suite("Live Deepgram long-stream WER", .serialized, .enabled(if: LiveDeepgramEnv.enabled))
struct LiveDeepgramLongStreamTests {
    @Test("Variant a: clean real-time pacing", .timeLimit(.minutes(6)))
    func cleanRealtime() async throws {
        let report = try await runLiveVariant(.clean)
        emit(report)
        #expect(report.finishError == nil)
        #expect(report.hypothesisWords > 0)
    }

    @Test("Variant b: 2 s stalls followed by catch-up bursts", .timeLimit(.minutes(6)))
    func burstsWithStalls() async throws {
        let report = try await runLiveVariant(.bursts)
        emit(report)
        #expect(report.finishError == nil)
        #expect(report.hypothesisWords > 0)
    }

    @Test("Variant c: 10 percent of chunks dropped at random", .timeLimit(.minutes(6)))
    func dropTenPercent() async throws {
        let report = try await runLiveVariant(.drop10)
        emit(report)
        #expect(report.finishError == nil)
        #expect(report.hypothesisWords > 0)
    }
}
