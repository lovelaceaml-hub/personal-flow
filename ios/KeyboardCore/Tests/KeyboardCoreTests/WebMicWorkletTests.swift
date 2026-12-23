import Foundation
import JavaScriptCore
import Testing
@testable import KeyboardCore

/// Unit tests for the AudioWorklet resampler in `WebMicScripts.worklet`, run in JavaScriptCore on
/// the Mac. The worklet is evaluated against stubs for `AudioWorkletProcessor`, `registerProcessor`
/// and `sampleRate`, then driven with 128-frame Float32 quanta exactly as the render thread would.
/// Each test builds its own JSContext, so tests can run in parallel.
@Suite("WebMicWorklet resampler (JavaScriptCore)")
struct WebMicWorkletTests {

    @Test("length, chunking, flush and 440 Hz pitch/amplitude hold for every input rate and duration")
    func resamplerContract() throws {
        for rate in [48000, 44100, 24000, 16000, 8000] {
            for seconds in [30.0, 120.0] {
                let h = try WorkletHarness()
                let run = try h.drive(rate: rate, seconds: seconds, tones: [(440, 0.5)])
                let tag = "rate \(rate) duration \(Int(seconds))s"

                // No drift: total output within +/- 2 samples of duration * 16000.
                let expected = Int((seconds * 16000).rounded())
                #expect(abs(run.total - expected) <= 2, "\(tag): total \(run.total), expected \(expected)")

                // Chunks: every posted chunk is 1600 samples except the flushed tail.
                let full = run.chunks.dropLast()
                #expect(full.allSatisfy { $0 == 1600 }, "\(tag): a non-final chunk is not 1600 samples")
                #expect(run.chunks.reduce(0, +) == run.total, "\(tag): chunk lengths do not sum to total")
                if let tail = run.chunks.last {
                    #expect(tail >= 1 && tail <= 1600, "\(tag): tail chunk length \(tail)")
                    #expect(tail == run.total % 1600 || (run.total % 1600 == 0 && tail == 1600),
                            "\(tag): tail \(tail) does not match total mod 1600")
                }

                // Flush: the remainder is posted, then {flushed:true} is the last message.
                #expect(run.flushIndex >= 0 && run.flushIndex == run.msgCount - 1,
                        "\(tag): flushed marker is not the final message")

                // Pitch and amplitude of a 440 Hz tone (window holds an integer number of cycles).
                let zc = try h.zeroCrossings()
                let expectedZC = Int((2 * 440 * seconds).rounded())
                #expect(abs(zc - expectedZC) <= 2, "\(tag): zero crossings \(zc), expected \(expectedZC)")
                let amp = try h.toneAmplitude(440)
                let ampError = abs(amp - 0.5) / 0.5
                #expect(ampError < 0.02, "\(tag): 440 Hz amplitude \(amp) vs 0.5 (error \(ampError))")

                print("WEBMIC_MEASURE length rate=\(rate) s=\(Int(seconds)) total=\(run.total) expected=\(expected) "
                      + "delta=\(run.total - expected) chunks=\(run.chunks.count) tail=\(run.chunks.last ?? -1) "
                      + "zc=\(zc)/\(expectedZC) amp440=\(String(format: "%.5f", amp))")
            }
        }
    }

    @Test("an 8 kHz route upsamples to 16 kHz with the right length, and keeps 440 Hz")
    func lowRateRouteUpsamples() throws {
        // Before the fractional-clock fix, a sub-16 kHz context emitted one sample per input sample,
        // so speech was played back at 2x speed and raised in pitch.
        let h = try WorkletHarness()
        let run = try h.drive(rate: 8000, seconds: 10, tones: [(440, 0.5)])
        #expect(abs(run.total - 160_000) <= 2, "8 kHz route: total \(run.total), expected 160000")
        let zc = try h.zeroCrossings()
        #expect(abs(zc - 8_800) <= 40, "8 kHz route: zero crossings \(zc), expected about 8800")
    }

    @Test("a flush with no buffered audio posts only the flushed marker")
    func emptyFlush() throws {
        let h = try WorkletHarness()
        let run = try h.feed(rate: 16000, samples: [])
        #expect(run.chunks.isEmpty)
        #expect(run.total == 0)
        #expect(run.msgCount == 1)
        #expect(run.flushIndex == 0)
    }

    @Test("Float to Int16 conversion: scaling, clipping at full scale, truncation")
    func int16Conversion() throws {
        let h = try WorkletHarness()
        // Rate 16000 means ratio 1, so each input sample maps to one output sample unchanged.
        let run = try h.feed(rate: 16000, samples: [1, -1, 2, -2, 0.5, -0.5, 0, 1.5, 0.25])
        #expect(run.total == 9)
        let out = try h.outputSamples()
        #expect(out == [32767, -32768, 32767, -32768, 16383, -16384, 0, 32767, 8191],
                "conversion gave \(out)")
    }

    @Test("Averaging downsampler: 7 kHz attenuation and aliasing from above 8 kHz (measured, not a pass/fail design gate)")
    func antiAliasingMeasurement() throws {
        // Input rate 48 kHz, 30 s. Output is 16 kHz, so anything above 8 kHz folds back.
        let h7 = try WorkletHarness()
        _ = try h7.drive(rate: 48000, seconds: 30, tones: [(7000, 0.5)])
        let a7 = try h7.toneAmplitude(7000)
        let att7 = 20 * log10(a7 / 0.5)
        print("WEBMIC_MEASURE tone 7000Hz at 48k: out amp \(String(format: "%.4f", a7)) attenuation \(String(format: "%.2f", att7)) dB")

        let h9 = try WorkletHarness()
        _ = try h9.drive(rate: 48000, seconds: 30, tones: [(9000, 0.5)])
        let leak9 = try h9.toneAmplitude(7000)
        print("WEBMIC_MEASURE tone 9000Hz at 48k (folds to 7000Hz): alias amp \(String(format: "%.4f", leak9)) level \(String(format: "%.2f", 20 * log10(leak9 / 0.5))) dB")

        let h12 = try WorkletHarness()
        _ = try h12.drive(rate: 48000, seconds: 30, tones: [(12000, 0.5)])
        let leak12 = try h12.toneAmplitude(4000)
        print("WEBMIC_MEASURE tone 12000Hz at 48k (folds to 4000Hz): alias amp \(String(format: "%.4f", leak12)) level \(String(format: "%.2f", 20 * log10(leak12 / 0.5))) dB")

        // Sanity only: the 7 kHz tone is not amplified, and the in-band tone is not lost.
        #expect(a7 < 0.5, "7 kHz tone was not attenuated at all")
        #expect(a7 > 0.1, "7 kHz tone was attenuated to nothing")
    }

    @Test("page embeds the worklet as a JS string literal that round-trips exactly")
    func pageRoundTrip() throws {
        let page = WebMicScripts.page
        #expect(!page.contains("__WORKLET__") && !page.contains("__TEST_TONE__"), "placeholder was not replaced")
        let literal = WebMicScripts.jsStringLiteral(WebMicScripts.worklet)
        #expect(page.contains("const WORKLET = " + literal + ";"), "escaped worklet literal is not in the page")

        // The worklet must not be able to close the enclosing <script> element.
        #expect(!WebMicScripts.worklet.contains("</script"))
        #expect(page.components(separatedBy: "</script>").count == 2, "page has an unexpected </script> count")

        let h = try WorkletHarness()
        let back = try h.js("(" + literal + ")").toString() ?? ""
        #expect(back == WebMicScripts.worklet, "string literal did not round-trip to the worklet source")
    }
}

// MARK: - JavaScriptCore harness

private struct WebMicJSFailure: Error, CustomStringConvertible {
    let description: String
}

private struct WorkletRun: Decodable {
    let chunks: [Int]
    let total: Int
    let flushIndex: Int
    let msgCount: Int
}

private final class WorkletHarness {
    let ctx: JSContext

    init() throws {
        guard let context = JSContext() else { throw WebMicJSFailure(description: "JSContext unavailable") }
        ctx = context
        try js(Self.stub)
        try js(WebMicScripts.worklet)
        try js(Self.helpers)
    }

    @discardableResult
    func js(_ script: String) throws -> JSValue {
        ctx.exception = nil
        guard let value = ctx.evaluateScript(script) else {
            throw WebMicJSFailure(description: "evaluateScript returned nil")
        }
        if let exc = ctx.exception {
            throw WebMicJSFailure(description: "JS exception: \(exc.toString() ?? "unknown")")
        }
        return value
    }

    func drive(rate: Int, seconds: Double, tones: [(Double, Double)]) throws -> WorkletRun {
        let list = "[" + tones.map { "[\($0.0),\($0.1)]" }.joined(separator: ",") + "]"
        return try decode(try js("driveTones(\(rate), \(seconds), \(list))").toString() ?? "")
    }

    func feed(rate: Int, samples: [Double]) throws -> WorkletRun {
        let list = "[" + samples.map { "\($0)" }.joined(separator: ",") + "]"
        return try decode(try js("feedSamples(\(rate), \(list))").toString() ?? "")
    }

    func toneAmplitude(_ freq: Double) throws -> Double {
        try js("toneAmp(\(freq))").toDouble()
    }

    func zeroCrossings() throws -> Int {
        Int(try js("zeroCrossings()").toInt32())
    }

    func outputSamples() throws -> [Int] {
        let json = try js("JSON.stringify(Array.from(__out))").toString() ?? "[]"
        return try JSONDecoder().decode([Int].self, from: Data(json.utf8))
    }

    private func decode(_ json: String) throws -> WorkletRun {
        try JSONDecoder().decode(WorkletRun.self, from: Data(json.utf8))
    }

    /// Stubs for the AudioWorklet global scope.
    private static let stub = """
    globalThis.__posted = [];
    class AudioWorkletProcessor {
      constructor() { this.port = { postMessage: (m) => { __posted.push(m); }, onmessage: null }; }
    }
    globalThis.registerProcessor = (name, cls) => { globalThis.__cls = cls; };
    """

    /// Driver helpers. Analysis runs in JS so the test does not bridge millions of samples.
    private static let helpers = """
    globalThis.newProc = function (rate) {
      globalThis.sampleRate = rate;
      __posted.length = 0;
      return new __cls();
    };
    globalThis.finish = function (p) {
      p.port.onmessage({ data: 'flush' });
      const chunks = []; const parts = []; let total = 0; let flushIndex = -1;
      for (let i = 0; i < __posted.length; i++) {
        const m = __posted[i];
        if (m.pcm) { chunks.push(m.pcm.length); parts.push(m.pcm); total += m.pcm.length; }
        if (m.flushed) flushIndex = i;
      }
      const out = new Int16Array(total); let o = 0;
      for (const q of parts) { out.set(q, o); o += q.length; }
      globalThis.__out = out;
      return { chunks: chunks, total: total, flushIndex: flushIndex, msgCount: __posted.length };
    };
    globalThis.driveTones = function (rate, seconds, tones) {
      const p = newProc(rate);
      const total = Math.round(rate * seconds);
      for (let off = 0; off < total; off += 128) {
        const len = Math.min(128, total - off);
        const f = new Float32Array(len);
        for (let i = 0; i < len; i++) {
          const t = (off + i) / rate; let s = 0;
          for (let k = 0; k < tones.length; k++) s += tones[k][1] * Math.sin(2 * Math.PI * tones[k][0] * t);
          f[i] = s;
        }
        p.process([[f]], [[]], {});
      }
      return JSON.stringify(finish(p));
    };
    globalThis.feedSamples = function (rate, values) {
      const p = newProc(rate);
      if (values.length) p.process([[Float32Array.from(values)]], [[]], {});
      return JSON.stringify(finish(p));
    };
    globalThis.toneAmp = function (freq) {
      const o = __out; const w = 2 * Math.PI * freq / 16000; let c = 0; let s = 0;
      for (let n = 0; n < o.length; n++) { const x = o[n] / 32767; c += x * Math.cos(w * n); s += x * Math.sin(w * n); }
      return 2 * Math.hypot(c, s) / o.length;
    };
    globalThis.zeroCrossings = function () {
      const o = __out; let c = 0;
      for (let n = 1; n < o.length; n++) { if ((o[n - 1] < 0) !== (o[n] < 0)) c++; }
      return c;
    };
    """
}
