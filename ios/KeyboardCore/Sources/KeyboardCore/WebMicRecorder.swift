#if os(iOS) && canImport(WebKit)
import Foundation
import PersonalFlowContracts
import UIKit
import WebKit

/// Records inside the keyboard extension through a hidden WKWebView's `getUserMedia`.
///
/// Why: iOS refuses `AVAudioSession` in keyboard extensions ("Mic start failed", proven on
/// device 2026-11-30), but WebKit's capture runs in its own process and was proven on the
/// same iPhone to deliver live microphone audio to the keyboard (`WebMicProbe`, "WORKS").
///
/// The page converts audio to 16 kHz mono PCM16 and posts ~85 ms chunks as base64. They are
/// written to a WAV (for the REST fallback and history) and handed to the live streamer.
@MainActor
public final class WebMicRecorder: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {

    public enum RecorderError: LocalizedError {
        case notAttached, pageNotReady, denied(String), fileFailed(String)
        public var errorDescription: String? {
            switch self {
            case .notAttached: return "Keyboard mic is not ready yet. Try again."
            case .pageNotReady: return "Keyboard mic is still starting. Try again."
            case .denied(let why): return "Microphone unavailable: \(why)"
            case .fileFailed(let why): return "Could not save audio: \(why)"
            }
        }
    }

    public private(set) var isRecording = false
    public private(set) var inputLevel: Float = 0

    private var webView: WKWebView?
    private weak var host: UIView?
    private var pageReady = false
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []
    private var startContinuation: CheckedContinuation<Void, Error>?
    private var stopContinuation: CheckedContinuation<Void, Never>?

    private var fileHandle: FileHandle?
    private var fileURL: URL?
    private var bytesWritten = 0
    private var peak: Float = 0
    private var onPCM: (@Sendable (Data) -> Void)?
    private var startedAt = Date()
    private var lastChunkAt: Date?
    private var maxGapMS = 0
    private var chunkCount = 0
    private var startNote = ""

    public override init() { super.init() }

    /// Adds the hidden web view to the keyboard and preloads the page so the first tap is fast.
    public func attach(to view: UIView) {
        host = view
        guard webView == nil else { return }
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(WeakHandler(self), name: "mic")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
        web.alpha = 0.01
        web.isUserInteractionEnabled = false
        web.uiDelegate = self
        web.navigationDelegate = self
        view.addSubview(web)
        webView = web
        pageReady = false
        web.loadHTMLString(Self.html, baseURL: URL(string: "https://localhost/"))
    }

    public func detach() {
        cancel()
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "mic")
        webView?.removeFromSuperview()
        webView = nil
        pageReady = false
    }

    // MARK: Recording

    public func start(to url: URL, onPCM16Chunk: (@Sendable (Data) -> Void)?) async throws {
        guard let webView else { throw RecorderError.notAttached }
        if !pageReady {
            await withCheckedContinuation { readyWaiters.append($0) }
        }
        guard pageReady else { throw RecorderError.pageNotReady }

        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: Self.wavHeader(dataBytes: 0)),
              let handle = try? FileHandle(forWritingTo: url) else {
            throw RecorderError.fileFailed("cannot create \(url.lastPathComponent)")
        }
        try? handle.seekToEnd()
        fileHandle = handle
        fileURL = url
        bytesWritten = 0
        peak = 0
        inputLevel = 0
        onPCM = onPCM16Chunk
        startedAt = Date()
        lastChunkAt = nil
        maxGapMS = 0
        chunkCount = 0

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            startContinuation = cont
            webView.evaluateJavaScript("startMic()", completionHandler: nil)
        }
        isRecording = true
    }

    /// Stops capture, flushes the last chunk and finalizes the WAV.
    public func finish() async -> (url: URL, seconds: Double, peak: Float)? {
        guard isRecording, let webView, let url = fileURL else { return nil }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            stopContinuation = cont
            webView.evaluateJavaScript("stopMic()", completionHandler: nil)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(800))
                self?.resumeStop()
            }
        }
        isRecording = false
        let wall = Date().timeIntervalSince(startedAt)
        closeFile()
        let seconds = Double(bytesWritten) / 2.0 / 16_000.0
        writeStats(wall: wall, audio: seconds)
        return (url, seconds, peak)
    }

    public func cancel() {
        guard isRecording || fileHandle != nil else { return }
        webView?.evaluateJavaScript("stopMic()", completionHandler: nil)
        isRecording = false
        resumeStop()
        let url = fileURL
        closeFile()
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    private func resumeStop() {
        stopContinuation?.resume()
        stopContinuation = nil
    }

    private func closeFile() {
        guard let handle = fileHandle else { return }
        try? handle.seek(toOffset: 0)
        try? handle.write(contentsOf: Self.wavHeader(dataBytes: bytesWritten))
        try? handle.close()
        fileHandle = nil
        onPCM = nil
        inputLevel = 0
    }

    private func appendChunk(_ data: Data) {
        guard let handle = fileHandle else { return }
        let now = Date()
        if let last = lastChunkAt { maxGapMS = max(maxGapMS, Int(now.timeIntervalSince(last) * 1000)) }
        lastChunkAt = now
        chunkCount += 1
        try? handle.write(contentsOf: data)
        bytesWritten += data.count
        var chunkPeak: Int16 = 0
        data.withUnsafeBytes { raw in
            for s in raw.bindMemory(to: Int16.self) {
                let m = s == Int16.min ? Int16.max : abs(s)
                if m > chunkPeak { chunkPeak = m }
            }
        }
        let level = Float(chunkPeak) / Float(Int16.max)
        inputLevel = level
        peak = max(peak, level)
        onPCM?(data)
    }

    // MARK: WebKit delegates

    public func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.grant)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        pageReady = true
        let waiters = readyWaiters
        readyWaiters = []
        waiters.forEach { $0.resume() }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        startContinuation?.resume(throwing: RecorderError.denied("web audio process ended"))
        startContinuation = nil
        resumeStop()
        isRecording = false
        pageReady = false
        webView.loadHTMLString(Self.html, baseURL: URL(string: "https://localhost/"))
    }

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        switch kind {
        case "started":
            startNote = (body["text"] as? String) ?? ""
            startContinuation?.resume()
            startContinuation = nil
        case "error":
            startContinuation?.resume(throwing: RecorderError.denied((body["text"] as? String) ?? "unknown"))
            startContinuation = nil
        case "pcm":
            if let b64 = body["b64"] as? String, let data = Data(base64Encoded: b64), !data.isEmpty {
                appendChunk(data)
            }
        case "stopped":
            resumeStop()
        default:
            break
        }
    }

    /// Content-free capture health for the last dictation: audio seconds received versus
    /// wall-clock seconds shows dropped audio; the largest gap shows stalls.
    private func writeStats(wall: Double, audio: Double) {
        guard let container = AppGroup.containerURL() else { return }
        let dir = container.appendingPathComponent("Library/Caches", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload: [String: Any] = [
            "at": ISO8601DateFormatter().string(from: Date()),
            "wallSeconds": (wall * 100).rounded() / 100,
            "audioSeconds": (audio * 100).rounded() / 100,
            "coverage": wall > 0 ? (audio / wall * 1000).rounded() / 1000 : 0,
            "chunks": chunkCount,
            "maxGapMS": maxGapMS,
            "peak": Double(peak),
            "start": startNote
        ]
        let url = dir.appendingPathComponent("webmic-stats.json")
        var history = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [[String: Any]] ?? []
        history.append(payload)
        if history.count > 20 { history.removeFirst(history.count - 20) }
        if let data = try? JSONSerialization.data(withJSONObject: history, options: [.prettyPrinted]) {
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: WAV

    static func wavHeader(dataBytes: Int) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        d.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + dataBytes))
        d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1)
        u32(16_000); u32(32_000); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(UInt32(dataBytes))
        return d
    }

    private static let html = """
    <!doctype html><html><body><script>
    // Capture runs in an AudioWorklet (audio render thread). The old ScriptProcessor ran on
    // the page's main thread, which WebKit throttles for a hidden view, dropping audio.
    const WORKLET = `
    class PCM16 extends AudioWorkletProcessor {
      constructor(){ super(); this.ratio = sampleRate/16000; this.acc=0; this.cnt=0; this.pos=0;
        this.buf = new Int16Array(1600); this.n = 0;
        this.port.onmessage = (e) => { if (e.data === 'flush') { this.flush(); this.port.postMessage({flushed:true}); } };
      }
      flush(){ if (this.n > 0) { this.port.postMessage({pcm: this.buf.slice(0, this.n)}); this.n = 0; } }
      process(inputs){
        const ch = inputs[0] && inputs[0][0];
        if (ch) {
          for (let i = 0; i < ch.length; i++) {
            this.acc += ch[i]; this.cnt++; this.pos += 1;
            if (this.pos >= this.ratio) {
              let v = this.acc / this.cnt; this.acc = 0; this.cnt = 0; this.pos -= this.ratio;
              v = Math.max(-1, Math.min(1, v));
              this.buf[this.n++] = v < 0 ? v * 0x8000 : v * 0x7FFF;
              if (this.n === this.buf.length) { this.port.postMessage({pcm: this.buf.slice(0)}); this.n = 0; }
            }
          }
        }
        return true;
      }
    }
    registerProcessor('pcm16', PCM16);`;
    let stream=null, ctx=null, src=null, node=null, flushWaiter=null;
    function post(o){ window.webkit.messageHandlers.mic.postMessage(o); }
    function toB64(int16){ const u8=new Uint8Array(int16.buffer, int16.byteOffset, int16.byteLength); let s=''; for(let i=0;i<u8.length;i+=0x8000){ s+=String.fromCharCode.apply(null,u8.subarray(i,i+0x8000)); } return btoa(s); }
    async function startMic(){
      try {
        stream = await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:false, noiseSuppression:false, autoGainControl:true, channelCount:1}});
        ctx = new (window.AudioContext||window.webkitAudioContext)();
        const url = URL.createObjectURL(new Blob([WORKLET], {type:'application/javascript'}));
        await ctx.audioWorklet.addModule(url);
        try { await ctx.resume(); } catch(e) {}
        src = ctx.createMediaStreamSource(stream);
        node = new AudioWorkletNode(ctx, 'pcm16', {numberOfInputs:1, numberOfOutputs:1, channelCount:1});
        node.port.onmessage = (e) => {
          if (e.data.pcm) post({kind:'pcm', b64: toB64(e.data.pcm)});
          if (e.data.flushed && flushWaiter) { const f = flushWaiter; flushWaiter = null; f(); }
        };
        src.connect(node); node.connect(ctx.destination);
        post({kind:'started', text: 'rate=' + ctx.sampleRate});
      } catch(e) { post({kind:'error', text: e.name + ': ' + e.message}); }
    }
    async function stopMic(){
      try {
        if (node) { await new Promise((res) => { flushWaiter = res; node.port.postMessage('flush'); setTimeout(res, 300); }); }
        if (node) node.disconnect(); if (src) src.disconnect();
        if (stream) stream.getTracks().forEach(t => t.stop());
        if (ctx) ctx.close();
      } catch(e) {}
      stream=null; ctx=null; src=null; node=null;
      post({kind:'stopped'});
    }
    </script></body></html>
    """
}

/// WKUserContentController retains its handlers; this breaks the cycle.
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: (any WKScriptMessageHandler)?
    init(_ target: any WKScriptMessageHandler) { self.target = target }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}
#endif
