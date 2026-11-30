#if os(iOS) && canImport(WebKit)
import AVFoundation
import Foundation
import Observation
import PersonalFlowContracts
import UIKit
import WebKit

/// SPIKE (2026-11-30): can the keyboard extension capture audio through a hidden
/// WKWebView's `getUserMedia`, given that `AVAudioSession` is refused inside keyboards?
///
/// Runs a 3-second capture, measures levels only (no audio is kept or sent anywhere), shows
/// the verdict in the keyboard and writes it to the App Group's `Library/Caches` so it can be
/// read off the phone with `devicectl`.
@MainActor
@Observable
public final class WebMicProbe: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {

    public private(set) var status: String = ""
    public private(set) var isRunning = false

    private var webView: WKWebView?
    private weak var host: UIView?
    private var log: [String] = []
    private var startedAt = Date()

    public override init() { super.init() }

    public func attach(to view: UIView) { host = view }

    public func run() {
        guard !isRunning else { return }
        isRunning = true
        log = []
        startedAt = Date()
        status = "Mic test: starting…"
        note("avPermission=\(AVAudioApplication.shared.recordPermission.rawValue)")

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(self, name: "probe")

        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
        web.alpha = 0.01
        web.isUserInteractionEnabled = false
        web.uiDelegate = self
        web.navigationDelegate = self
        host?.addSubview(web)
        webView = web
        note("hostAttached=\(host != nil)")
        web.loadHTMLString(Self.html, baseURL: URL(string: "https://localhost/"))

        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(12))
            guard let self, self.isRunning else { return }
            self.finish(verdict: "TIMEOUT")
        }
    }

    // MARK: WKUIDelegate: grant the page's mic request (the page is our own local HTML).

    public func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        note("permissionRequest type=\(type.rawValue)")
        decisionHandler(.grant)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        note("pageLoaded")
        webView.evaluateJavaScript("startProbe()", completionHandler: nil)
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(verdict: "PAGE_FAIL \(error.localizedDescription)")
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(verdict: "WEB_PROCESS_CRASHED")
    }

    // MARK: Messages from the page

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        let text = (body["text"] as? String) ?? ""
        switch kind {
        case "log":
            note(text)
            status = "Mic test: \(text)"
        case "done":
            finish(verdict: text)
        default:
            break
        }
    }

    private func note(_ s: String) {
        let t = String(format: "%.2f", Date().timeIntervalSince(startedAt))
        log.append("[\(t)s] \(s)")
    }

    private func finish(verdict: String) {
        guard isRunning else { return }
        isRunning = false
        note("VERDICT \(verdict)")
        status = "Mic test: \(verdict)"
        webView?.configuration.userContentController.removeScriptMessageHandler(forName: "probe")
        webView?.removeFromSuperview()
        webView = nil
        writeResult()
    }

    private func writeResult() {
        guard let container = AppGroup.containerURL() else { return }
        let dir = container.appendingPathComponent("Library/Caches", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload: [String: Any] = [
            "at": ISO8601DateFormatter().string(from: Date()),
            "os": UIDevice.current.systemVersion,
            "log": log
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) {
            try? data.write(to: dir.appendingPathComponent("webmic-probe.json"), options: .atomic)
        }
    }

    // Levels only: the page never keeps or sends audio.
    private static let html = """
    <!doctype html><html><body><script>
    function post(kind, text){ window.webkit.messageHandlers.probe.postMessage({kind:kind, text:String(text)}); }
    async function startProbe(){
      post('log', 'secure=' + window.isSecureContext + ' md=' + !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia));
      if (!navigator.mediaDevices || !navigator.mediaDevices.getUserMedia) { post('done', 'NO_GETUSERMEDIA'); return; }
      let stream;
      try {
        stream = await navigator.mediaDevices.getUserMedia({audio:{echoCancellation:false, noiseSuppression:false, autoGainControl:true, channelCount:1}});
      } catch (e) { post('done', 'GUM_DENIED ' + e.name + ': ' + e.message); return; }
      const track = stream.getAudioTracks()[0];
      post('log', 'track=' + (track ? track.label + ' state=' + track.readyState : 'none'));
      const ctx = new (window.AudioContext || window.webkitAudioContext)();
      try { await ctx.resume(); } catch(e) {}
      post('log', 'ctx=' + ctx.state + ' rate=' + ctx.sampleRate);
      const src = ctx.createMediaStreamSource(stream);
      const proc = ctx.createScriptProcessor(4096, 1, 1);
      let frames = 0, peak = 0, buffers = 0;
      proc.onaudioprocess = (ev) => {
        const d = ev.inputBuffer.getChannelData(0);
        buffers++; frames += d.length;
        for (let i = 0; i < d.length; i++) { const a = Math.abs(d[i]); if (a > peak) peak = a; }
      };
      src.connect(proc); proc.connect(ctx.destination);
      post('log', 'listening… speak now');
      setTimeout(() => {
        try { proc.disconnect(); src.disconnect(); stream.getTracks().forEach(t => t.stop()); ctx.close(); } catch(e) {}
        const ok = buffers > 0 && peak > 0.01;
        post('done', (ok ? 'WORKS' : (buffers > 0 ? 'SILENT' : 'NO_AUDIO')) + ' buffers=' + buffers + ' frames=' + frames + ' peak=' + peak.toFixed(4) + ' rate=' + ctx.sampleRate);
      }, 3000);
    }
    </script></body></html>
    """
}
#endif
