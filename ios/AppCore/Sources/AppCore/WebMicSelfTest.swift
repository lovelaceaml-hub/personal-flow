#if DEBUG && os(iOS) && canImport(WebKit)
import AVFoundation
import Foundation
import KeyboardCore
import UIKit
import SwiftUI

/// DEBUG-only simulator self-test for the keyboard's WKWebView capture path, used because
/// the XCTest runner will not attach to the simulator on this Mac. Launch the app with
/// `-pfWebMicSelfTest`; it records a synthetic 440 Hz tone for 20 s through the real
/// WebMicRecorder and writes measurements to Documents/webmic-selftest.json.
@MainActor
public enum WebMicSelfTest {
    public static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains("-pfWebMicSelfTest") || onlyDrawsLayouts
    }

    /// `-pfKeyboardLayouts` draws the keyboard arrangements to Documents and tests nothing.
    private static var onlyDrawsLayouts: Bool {
        ProcessInfo.processInfo.arguments.contains("-pfKeyboardLayouts")
    }

    // A shell-originated URL prompts for confirmation on a new simulator.
    // Use the test app itself as the source, then require iOS to deliver the
    // matching URL through the scene's onOpenURL callback and production router.
    private static var received: (KeyboardAppRoute, AppPlace)?

    public static func recordKeyboardRoute(_ url: URL) {
        guard isRequested, let route = KeyboardAppRoute(url: url),
              let place = AppPlace.keyboardDestination(for: url) else { return }
        received = (route, place)
    }

    private static func checkRoute(_ route: KeyboardAppRoute, place: AppPlace) async -> Bool {
        received = nil
        guard await UIApplication.shared.open(route.url) else { return false }
        for _ in 0..<60 {
            if let received { return received.0 == route && received.1 == place }
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return false }
        }
        return false
    }

    private static func practicePreviews(in view: UIView, directory: URL) async -> Bool {
        guard let parent = (view as? UIWindow)?.rootViewController else { return false }
        for (name, width, active) in [("practice", 390, false), ("practice-compact", 320, true)] {
            let host = UIHostingController(rootView: SwipePracticePreview.screen(active: active))
            parent.addChild(host)
            host.view.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: 780)
            parent.view.addSubview(host.view)
            host.didMove(toParent: parent)
            defer {
                host.willMove(toParent: nil)
                host.view.removeFromSuperview()
                host.removeFromParent()
            }
            host.view.layoutIfNeeded()
            try? await Task.sleep(for: .milliseconds(320))
            let image = UIGraphicsImageRenderer(bounds: host.view.bounds).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            guard let data = image.pngData() else { return false }
            do { try data.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic) }
            catch { return false }
        }
        return true
    }

    public static func run(in view: UIView) async {
        var out: [String: Any] = ["started": ISO8601DateFormatter().string(from: Date())]
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        if onlyDrawsLayouts {
            guard let window = view as? UIWindow else { return }
            let names = await KeyboardLayoutPreview.render(in: window, to: docs)
            try? JSONSerialization.data(withJSONObject: names).write(to: docs.appendingPathComponent("layouts.json"))
            return
        }
        defer {
            if let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: docs.appendingPathComponent("webmic-selftest.json"), options: .atomic)
            }
        }

        // 1. 20 s tone: coverage, ordering, WAV, frequency, peak, finish latency.
        let recorder = WebMicRecorder()
        recorder.syntheticToneHz = 440
        let attached = Date()
        recorder.attach(to: view)
        // With the page ready, `start` has nothing to wait for. The time is reported, so a slow page is still seen.
        let page = await recorder.waitForPage(seconds: 60)
        out["pageLoadMS"] = Int(Date().timeIntervalSince(attached) * 1000)
        out["pageLoads"] = page.loads
        guard page.isReady else {
            out["startError"] = "The microphone page did not load within 60 seconds."
            return
        }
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
        out["spellingReference"] = KeyboardSelfTest.spellingReference()
        out["measured"] = KeyboardSelfTest.measured
        out["practicePreviews"] = await practicePreviews(in: view, directory: docs)
        out["quickNoteAudio"] = (try? checkNoteWriter(in: docs)) == true
        out["routeSettings"] = await checkRoute(.settings, place: .side(.settings))
        out["routeSetup"] = await checkRoute(.setup, place: .side(.settings))
        out["routeHome"] = await checkRoute(.home, place: .tab(.today))
        out["done"] = true
    }

    // Exercise the actual companion app writer with both stereo memory layouts. Immediately
    // reuse the tap buffer, then close while conversion is queued and read the saved file.
    private static func checkNoteWriter(in directory: URL) throws -> Bool {
        for interleaved in [true, false] {
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000,
                                             channels: 2, interleaved: interleaved),
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4800) else { return false }
            let url = directory.appendingPathComponent("writer-\(UUID().uuidString).wav")
            defer { try? FileManager.default.removeItem(at: url) }
            buffer.frameLength = buffer.frameCapacity
            let writer = try RecordingWriter(url: url)
            let buffers = UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList)
            for index in 0..<6 {
                for channel in buffers {
                    guard let bytes = channel.mData else { return false }
                    let samples = bytes.assumingMemoryBound(to: Float.self)
                    for n in 0..<(Int(channel.mDataByteSize) / 4) {
                        let frame = interleaved ? n / 2 : n
                        samples[n] = 0.3 * sin(Float(frame + index * 4800) * 0.06)
                    }
                }
                writer.append(buffer)
                for channel in buffers {
                    guard let bytes = channel.mData else { return false }
                    memset(bytes, 0, Int(channel.mDataByteSize))
                }
            }
            let summary = writer.close()
            let file = try AVAudioFile(forReading: url)
            guard summary.complete, (0.58...0.61).contains(summary.seconds), summary.peak > 0.1,
                  file.fileFormat.channelCount == 1, file.fileFormat.sampleRate == 16_000,
                  file.length == Int64((summary.seconds * 16_000).rounded()) else { return false }
            let broken = try RecordingWriter(url: directory.appendingPathComponent("broken-\(UUID().uuidString).wav"),
                                             makeConverter: { _, _ in nil })
            broken.append(buffer)
            let failure = broken.close()
            try? FileManager.default.removeItem(at: failure.url)
            if failure.complete { return false }
        }
        return true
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
