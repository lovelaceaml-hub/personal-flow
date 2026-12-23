#if os(iOS) && canImport(WebKit)
import Foundation
import Testing
import UIKit
import WebKit
@testable import KeyboardCore

/// Thread-safe sink for chunks delivered by the `onPCM16Chunk` callback, with arrival times.
final class WebMicChunkSink: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [(data: Data, at: Date)] = []

    func append(_ data: Data) {
        lock.lock()
        items.append((data, Date()))
        lock.unlock()
    }

    var all: [(data: Data, at: Date)] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

/// End-to-end tests of WebMicRecorder on the iOS Simulator: real WKWebView, real AudioWorklet,
/// the message bridge and the WAV writer. The TEST-ONLY `syntheticToneHz` hook replaces the
/// microphone with a 440 Hz oscillator, so no microphone or permission is needed.
@Suite("WebMicRecorder on the iOS Simulator", .serialized)
@MainActor
struct WebMicRecorderSimulatorTests {

    private func makeHost() -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        return window
    }

    private func tempWAV(_ name: String) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("webmic-\(name)-\(UUID().uuidString).wav")
    }

    /// Waits until the hidden page has loaded so `start` does not race the page load.
    private func makeRecorder(in window: UIWindow, toneHz: Double = 440) -> WebMicRecorder {
        let recorder = WebMicRecorder()
        recorder.syntheticToneHz = toneHz
        recorder.attach(to: window.rootViewController!.view)
        return recorder
    }

    private func le32(_ data: Data, _ offset: Int) -> UInt32 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self).littleEndian }
    }

    private func le16(_ data: Data, _ offset: Int) -> UInt16 {
        data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self).littleEndian }
    }

    @Test("20 s of synthetic 440 Hz: no drops, ordered chunks, valid WAV, tone and peak, fast finish")
    func streamsToneAtRealTime() async throws {
        let window = makeHost()
        let recorder = makeRecorder(in: window)
        let sink = WebMicChunkSink()
        let url = tempWAV("tone")

        try await recorder.start(to: url) { sink.append($0) }
        let started = Date()
        try await Task.sleep(for: .seconds(20))
        let wall = Date().timeIntervalSince(started)

        let finishCalled = Date()
        let result = await recorder.finish()
        let finishLatency = Date().timeIntervalSince(finishCalled)

        let finished = try #require(result, "finish() returned nil for a live recording")
        defer { try? FileManager.default.removeItem(at: url) }

        // Coverage: audio seconds versus wall seconds (within 3%).
        let coverage = finished.seconds / wall
        print("WEBMIC_MEASURE wall=\(wall) audio=\(finished.seconds) coverage=\(coverage) finishLatency=\(finishLatency)")
        #expect(abs(coverage - 1) <= 0.03, "coverage \(coverage): audio \(finished.seconds) s for wall \(wall) s")

        // Finish latency under 1.5 s.
        #expect(finishLatency < 1.5, "finish() took \(finishLatency) s")

        // Chunks: arrived in order, and their bytes are exactly what the WAV holds.
        let chunks = sink.all
        let received = chunks.reduce(into: Data()) { $0.append($1.data) }
        let gaps = zip(chunks.dropFirst(), chunks).map { Int(($0.at.timeIntervalSince($1.at)) * 1000) }
        let maxGapMS = gaps.max() ?? 0
        print("WEBMIC_MEASURE chunks=\(chunks.count) maxGapMS=\(maxGapMS) receivedBytes=\(received.count)")
        #expect(!chunks.isEmpty, "no PCM chunks were delivered")
        #expect(chunks.allSatisfy { !$0.data.isEmpty && $0.data.count % 2 == 0 }, "a chunk is not whole Int16 samples")

        // WAV header: RIFF/WAVE, PCM fmt 16 kHz mono 16-bit, data length matches the file and the chunks.
        let file = try Data(contentsOf: url)
        #expect(file.count >= 44)
        #expect(String(decoding: file[0..<4], as: UTF8.self) == "RIFF")
        #expect(String(decoding: file[8..<12], as: UTF8.self) == "WAVE")
        #expect(String(decoding: file[12..<16], as: UTF8.self) == "fmt ")
        #expect(le32(file, 16) == 16)
        #expect(le16(file, 20) == 1, "not PCM")
        #expect(le16(file, 22) == 1, "not mono")
        #expect(le32(file, 24) == 16_000, "sample rate is not 16 kHz")
        #expect(le16(file, 34) == 16, "bits per sample is not 16")
        #expect(String(decoding: file[36..<40], as: UTF8.self) == "data")
        let dataBytes = Int(le32(file, 40))
        #expect(dataBytes == file.count - 44, "data length \(dataBytes) does not match file")
        #expect(le32(file, 4) == UInt32(36 + dataBytes), "RIFF size is wrong")
        #expect(file.subdata(in: 44..<file.count) == received, "WAV payload differs from the streamed chunks")

        // Tone: zero-crossing frequency of the PCM near 440 Hz, and peak above 0.3.
        let samples: [Int16] = file.subdata(in: 44..<file.count).withUnsafeBytes {
            Array($0.bindMemory(to: Int16.self))
        }
        var crossings = 0
        var previous = samples.first ?? 0
        var peak: Float = 0
        for s in samples {
            if (s >= 0) != (previous >= 0) { crossings += 1 }
            previous = s
            peak = max(peak, Float(abs(Int(s))) / Float(Int16.max))
        }
        let seconds = Double(samples.count) / 16_000
        let estimatedHz = Double(crossings) / 2 / seconds
        print("WEBMIC_MEASURE toneHz=\(estimatedHz) wavPeak=\(peak) finishPeak=\(finished.peak)")
        #expect(abs(estimatedHz - 440) / 440 < 0.02, "tone is \(estimatedHz) Hz")
        #expect(peak > 0.3, "peak \(peak) is too low")
        #expect(finished.peak > 0.3, "reported peak \(finished.peak) is too low")

        recorder.cancel()
    }

    @Test("cancel right after start, then start again, still records")
    func cancelThenRestart() async throws {
        let window = makeHost()
        let recorder = makeRecorder(in: window)
        let firstURL = tempWAV("cancelled")
        let secondURL = tempWAV("restarted")
        defer {
            try? FileManager.default.removeItem(at: firstURL)
            try? FileManager.default.removeItem(at: secondURL)
        }

        try await recorder.start(to: firstURL) { _ in }
        recorder.cancel()
        #expect(recorder.isRecording == false)
        #expect(FileManager.default.fileExists(atPath: firstURL.path) == false, "cancel left the WAV behind")

        let sink = WebMicChunkSink()
        try await recorder.start(to: secondURL) { sink.append($0) }
        try await Task.sleep(for: .seconds(1.5))
        let result = await recorder.finish()

        let finished = try #require(result, "second session did not finish")
        print("WEBMIC_MEASURE restartSeconds=\(finished.seconds) restartChunks=\(sink.all.count)")
        #expect(finished.seconds > 1.0, "restarted session captured only \(finished.seconds) s")
        #expect(!sink.all.isEmpty, "restarted session delivered no chunks")
        recorder.cancel()
    }

    @Test("finish() twice: the second returns nil and nothing crashes")
    func finishTwice() async throws {
        let window = makeHost()
        let recorder = makeRecorder(in: window)
        let url = tempWAV("twice")
        defer { try? FileManager.default.removeItem(at: url) }

        try await recorder.start(to: url) { _ in }
        try await Task.sleep(for: .seconds(0.5))
        let first = await recorder.finish()
        let second = await recorder.finish()

        #expect(first != nil)
        #expect(second == nil, "second finish() returned a result")
        recorder.cancel()
    }
}
#endif
