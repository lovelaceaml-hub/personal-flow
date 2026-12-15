#if DEBUG && os(iOS) && canImport(WebKit)
import Foundation
import KeyboardCore
import UIKit

/// DEBUG-only simulator self-test for the keyboard's WKWebView capture path, used because
/// the XCTest runner will not attach to the simulator on this Mac. Launch the app with
/// `-pfWebMicSelfTest`; it records a synthetic 440 Hz tone for 20 s through the real
/// WebMicRecorder and writes measurements to Documents/webmic-selftest.json.
@MainActor
public enum WebMicSelfTest {
    public static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-pfWebMicSelfTest")
    }

    public static func run(in view: UIView) async {
        var out: [String: Any] = ["started": ISO8601DateFormatter().string(from: Date())]
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        defer {
            if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: docs.appendingPathComponent("webmic-selftest.json"), options: .atomic)
            }
        }

        // 1. 20 s tone: coverage, ordering, WAV, frequency, peak, finish latency.
        let recorder = WebMicRecorder()
        recorder.syntheticToneHz = 440
        recorder.attach(to: view)
        let url = docs.appendingPathComponent("selftest.wav")
        let arrivals = ArrivalLog()
        do {
            try await recorder.start(to: url) { arrivals.add($0.count) }
        } catch {
            out["startError"] = error.localizedDescription
            return
        }
        let t0 = Date()
        try? await Task.sleep(for: .seconds(20))
        let wall = Date().timeIntervalSince(t0)
        let f0 = Date()
        let summary = await recorder.finish()
        out["finishLatencyMS"] = Int(Date().timeIntervalSince(f0) * 1000)
        out["wallSeconds"] = wall
        if let summary {
            out["audioSeconds"] = summary.seconds
            out["coverage"] = summary.seconds / wall
            out["peak"] = Double(summary.peak)
            out["complete"] = summary.complete
            out["interrupted"] = summary.interrupted
        } else {
            out["summary"] = "nil"
        }
        out["chunks"] = arrivals.count
        out["maxGapMS"] = arrivals.maxGapMS
        if let data = try? Data(contentsOf: url), data.count > 44 {
            let le32 = { (o: Int) in data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt32.self).littleEndian } }
            out["wavHeaderOK"] = String(data: data[0..<4], encoding: .ascii) == "RIFF"
                && Int(le32(4)) == data.count - 8 && Int(le32(40)) == data.count - 44 && le32(24) == 16_000
            // Zero-crossing frequency estimate.
            let samples: [Int16] = data[44...].withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            var crossings = 0
            for i in 1..<samples.count where (samples[i - 1] < 0) != (samples[i] < 0) { crossings += 1 }
            out["toneHz"] = Double(crossings) / 2 / (Double(samples.count) / 16_000)
        }
        try? FileManager.default.removeItem(at: url)

        // 2. Cancel then immediately start again: second recording must work.
        let r2 = WebMicRecorder()
        r2.syntheticToneHz = 440
        r2.attach(to: view)
        let url2 = docs.appendingPathComponent("selftest2.wav")
        do {
            try await r2.start(to: url2, onPCM16Chunk: nil)
            r2.cancel()
            try await r2.start(to: url2, onPCM16Chunk: nil)
            try? await Task.sleep(for: .seconds(3))
            let s2 = await r2.finish()
            out["restartAudioSeconds"] = s2?.seconds ?? -1
            out["restartComplete"] = s2?.complete ?? false
            let s3 = await r2.finish()
            out["secondFinishIsNil"] = (s3 == nil)
        } catch {
            out["restartError"] = error.localizedDescription
        }
        try? FileManager.default.removeItem(at: url2)
        for (name, passed) in await KeyboardSelfTest.run(in: view) {
            out[name] = passed
        }
        out["done"] = true
    }
}

private final class ArrivalLog: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Date?
    private(set) var count = 0
    private(set) var maxGapMS = 0
    func add(_ bytes: Int) {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        if let last { maxGapMS = max(maxGapMS, Int(now.timeIntervalSince(last) * 1000)) }
        last = now
        count += 1
    }
}
#endif
