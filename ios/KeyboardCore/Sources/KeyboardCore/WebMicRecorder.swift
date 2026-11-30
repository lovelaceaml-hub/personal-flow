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
        closeFile()
        return (url, Double(bytesWritten) / 2.0 / 16_000.0, peak)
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
    let stream=null, ctx=null, src=null, proc=null;
    let acc=0, cnt=0, pos=0, ratio=3;
    function post(o){ window.webkit.messageHandlers.mic.postMessage(o); }
    function toB64(int16){ const u8=new Uint8Array(int16.buffer); let s=''; for(let i=0;i<u8.length;i+=0x8000){ s+=String.fromCharCode.apply(null,u8.subarray(i,i+0x8000)); } return btoa(s); }
    async function startMic(){
      try {
        stream = await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:false, noiseSuppression:false, autoGainControl:true, channelCount:1}});
        ctx = new (window.AudioContext||window.webkitAudioContext)();
        try { await ctx.resume(); } catch(e) {}
        ratio = ctx.sampleRate/16000; acc=0; cnt=0; pos=0;
        src = ctx.createMediaStreamSource(stream);
        proc = ctx.createScriptProcessor(2048,1,1);
        proc.onaudioprocess = (ev) => {
          const d = ev.inputBuffer.getChannelData(0);
          const out = [];
          for (let i=0;i<d.length;i++){ acc+=d[i]; cnt++; pos+=1; if(pos>=ratio){ out.push(acc/cnt); acc=0; cnt=0; pos-=ratio; } }
          const pcm = new Int16Array(out.length);
          for (let j=0;j<out.length;j++){ let v=Math.max(-1,Math.min(1,out[j])); pcm[j] = v<0 ? v*0x8000 : v*0x7FFF; }
          if (pcm.length) post({kind:'pcm', b64: toB64(pcm)});
        };
        src.connect(proc); proc.connect(ctx.destination);
        post({kind:'started'});
      } catch(e) { post({kind:'error', text: e.name + ': ' + e.message}); }
    }
    function stopMic(){
      try { if(proc){proc.onaudioprocess=null; proc.disconnect();} if(src) src.disconnect(); if(stream) stream.getTracks().forEach(t=>t.stop()); if(ctx) ctx.close(); } catch(e) {}
      stream=null; ctx=null; src=null; proc=null;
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
