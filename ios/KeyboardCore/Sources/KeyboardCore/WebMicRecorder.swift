#if os(iOS) && canImport(WebKit)
import Foundation
import PersonalFlowContracts
import UIKit
import WebKit

/// Records inside the keyboard extension through a hidden WKWebView's `getUserMedia`.
///
/// Why: iOS refuses `AVAudioSession` in keyboard extensions ("Mic start failed", proven on
/// device 2026-11-30), but WebKit's capture runs in its own process and was proven on the
/// same iPhone to deliver live microphone audio to the keyboard.
///
/// The page converts audio to 16 kHz mono PCM16 and posts 100 ms chunks as base64. They are
/// written to a WAV (for the REST fallback and history) and handed to the live streamer.
///
/// Session integrity: every start gets a new generation. Messages from the page carry the
/// generation, and anything from another generation is ignored. Startup and stop each have a
/// deadline, and every suspended continuation is resumed exactly once.
@MainActor
public final class WebMicRecorder: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {

    enum RecorderError: LocalizedError {
        case notAttached, pageNotReady, startTimedOut, denied(String), fileFailed(String)
        var errorDescription: String? {
            switch self {
            case .notAttached: return "Keyboard mic is not ready yet. Try again."
            case .pageNotReady: return "Keyboard mic is still starting. Try again."
            case .startTimedOut: return "The mic did not start. Try again."
            case .denied(let why): return "Microphone unavailable: \(why)"
            case .fileFailed(let why): return "Could not save audio: \(why)"
            }
        }
    }

    /// What a finished capture reports.
    /// - `complete`: false when the page did not acknowledge the stop in time or a file write
    ///   failed. The audio written so far is still valid and can be transcribed.
    /// - `interrupted`: the mic was muted for over a second, its track ended, its audio context
    ///   was suspended, or the web process died. Nothing from this capture should be pasted.
    public struct CaptureSummary: Sendable {
        let url: URL
        public let seconds: Double
        public let peak: Float
        let speechSeconds: Double
        public let complete: Bool
        public let interrupted: Bool
    }

    private(set) var isRecording = false
    private(set) var inputLevel: Float = 0

    private var webView: WKWebView?
    private weak var host: UIView?
    private var pageReady = false
    private var pageLoad: WKNavigation?
    private var pageLoading = false
    private var failedLoads = 0
    /// How often the page was loaded. More than once means that a load failed or iOS ended the page's process.
    private(set) var pageLoads = 0
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []
    private var readyTimeout: Task<Void, Never>?
    private var startContinuation: CheckedContinuation<Void, Error>?
    private var startTimeout: Task<Void, Never>?
    private var stopContinuation: CheckedContinuation<Bool, Never>?
    private var stopTimeout: Task<Void, Never>?

    /// Bumped on every start and cancel. Messages tagged with another generation are ignored.
    private var generation = 0

    private var fileHandle: FileHandle?
    private var fileURL: URL?
    private var bytesWritten = 0
    private var peak: Float = 0
    private var onPCM: (@Sendable (Data) -> Void)?
    private var startedAt = Date()
    private var lastChunkAt: Date?
    private var lastSoundAt: Date?
    private var firstChunkAt: Date?
    private var maxGapMS = 0
    private var chunkCount = 0
    private var chunkRMS: [Double] = []
    private var startNote = ""
    /// The microphone iOS chose, as it names it. Shown while listening, and never saved.
    private(set) var microphoneName = ""
    private var writeFailed = false
    private var interrupted = false
    private var lostMidRecording = false
    private var muteStartedAt: Date?
    private var muteCount = 0
    private var mutedMS = 0
    private var shortMute = false
    private var endedCount = 0
    private var suspendCount = 0

    /// True once the capture has been interrupted (mic muted for over a second, track ended,
    /// audio suspended, or web process lost). The owner should stop and discard the capture.
    var wasInterrupted: Bool { interrupted || lostMidRecording }

    /// Real sound has arrived. A blocked microphone delivers only zeros.
    var hasSound: Bool { peak > 0 }
    var capturedSeconds: Double { Double(bytesWritten) / 32_000 }
    /// How long the microphone has been in use, also when some of the sound did not arrive or could not be written.
    var secondsInUse: Double { max(capturedSeconds, Date().timeIntervalSince(firstChunkAt ?? startedAt)) }
    /// Sound that never arrived between the first and the last of it.
    var missingSeconds: Double {
        guard let firstChunkAt, let lastChunkAt else { return 0 }
        return max(0, lastChunkAt.timeIntervalSince(firstChunkAt) - capturedSeconds)
    }
    var cannotGoOn: Bool { wasInterrupted || writeFailed }
    var secondsSinceAudio: Double { Date().timeIntervalSince(lastChunkAt ?? startedAt) }
    var secondsSinceSound: Double { Date().timeIntervalSince(lastSoundAt ?? startedAt) }

    /// TEST ONLY: record a synthetic tone at this frequency instead of the microphone.
    #if DEBUG
    public var syntheticToneHz: Double?
    #else
    var syntheticToneHz: Double? { nil }   // test hook compiled out of release builds
    #endif

    public override init() { super.init() }

    /// The page stays for as long as somebody records or finishes with it, also after its keyboard has gone.
    isolated deinit { detach() }

    /// Adds the hidden web view to the keyboard and preloads the page so the first tap is fast.
    /// A recording that outlived its keyboard moves to the one on screen now.
    public func attach(to view: UIView) {
        host = view
        if let webView {
            if webView.superview !== view { view.addSubview(webView) }
            return
        }
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(WeakHandler(self), name: "mic")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 2, height: 2), configuration: config)
        web.alpha = 0.01
        web.isUserInteractionEnabled = false
        web.uiDelegate = self
        web.navigationDelegate = self
        view.addSubview(web)
        webView = web
        loadPage()
    }

    /// Removes the web view for good. Without this each one would stay in the keyboard that showed it last, as
    /// `KeyboardHost` explains.
    func detach() {
        webView?.configuration.userContentController.removeAllScriptMessageHandlers()
        webView?.removeFromSuperview()
        webView = nil
        pageReady = false
        pageLoading = false
    }

    private func loadPage() {
        pageReady = false
        pageLoading = true
        pageLoads += 1
        pageLoad = webView?.loadHTMLString(Self.html, baseURL: URL(string: "https://localhost/"))
    }

    private func reloadPage(after event: WebMicDecisions.PageEvent) {
        if WebMicDecisions.reloadsPage(after: event, ready: pageReady, loading: pageLoading,
                                       failedLoads: failedLoads) { loadPage() }
    }

    #if DEBUG
    /// TEST ONLY: waits for the page before the first start. A simulator that has just started can need longer for its
    /// first page than the 6 seconds a person is made to wait. Never cuts a load short, and begins a new one only after one failed.
    public func waitForPage(seconds: Int) async -> (isReady: Bool, loads: Int) {
        for _ in 0..<(seconds * 20) where !pageReady {
            reloadPage(after: .startRequested)
            try? await Task.sleep(for: .milliseconds(50))
        }
        return (pageReady, pageLoads)
    }
    #endif

    // MARK: Recording

    public func start(to url: URL, onPCM16Chunk: (@Sendable (Data) -> Void)?) async throws {
        guard let webView else { throw RecorderError.notAttached }
        // A new start supersedes any earlier session that is still running or starting.
        if isRecording || fileHandle != nil || startContinuation != nil { cancel() }
        generation += 1
        let gen = generation

        reloadPage(after: .startRequested)
        if !pageReady {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                readyWaiters.append(cont)
                readyTimeout?.cancel()
                readyTimeout = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(6)) } catch { return }
                    self?.pageLoading = false   // stuck: the next start loads it again
                    self?.resumeReadyWaiters()
                }
            }
        }
        guard gen == generation else { throw CancellationError() }
        guard pageReady else { throw RecorderError.pageNotReady }

        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard FileManager.default.createFile(atPath: url.path, contents: Self.wavHeader(dataBytes: 0)),
              let handle = try? FileHandle(forWritingTo: url) else {
            throw RecorderError.fileFailed("cannot create \(url.lastPathComponent)")
        }
        guard (try? handle.seekToEnd()) == 44 else {
            try? handle.close()
            try? FileManager.default.removeItem(at: url)
            throw RecorderError.fileFailed("cannot initialize audio header")
        }
        fileHandle = handle
        fileURL = url
        bytesWritten = 0
        peak = 0
        inputLevel = 0
        onPCM = onPCM16Chunk
        startedAt = Date()
        lastChunkAt = nil
        lastSoundAt = nil
        firstChunkAt = nil
        maxGapMS = 0
        chunkCount = 0
        chunkRMS = []
        startNote = ""
        microphoneName = ""
        writeFailed = false
        interrupted = false
        lostMidRecording = false
        muteStartedAt = nil
        muteCount = 0
        mutedMS = 0
        shortMute = false
        endedCount = 0
        suspendCount = 0

        do {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                startContinuation = cont
                startTimeout?.cancel()
                startTimeout = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    self?.settleStart(RecorderError.startTimedOut, gen: gen)
                }
                let hz = syntheticToneHz.map { String($0) } ?? "null"
                // Trailing `void 0`: startMic is async, and returning its Promise makes WebKit report
                // "unsupported type" as an error (caught by the simulator self-test).
                webView.evaluateJavaScript("startMic(\(gen), \(hz)); void 0") { [weak self] _, error in
                    guard let message = error?.localizedDescription else { return }
                    Task { @MainActor in
                        self?.settleStart(RecorderError.denied(message), gen: gen)
                    }
                }
            }
        } catch {
            // Only clean up if this start is still the current one; cancel() already did it otherwise.
            if gen == generation {
                webView.evaluateJavaScript("stopMic(\(gen))", completionHandler: nil)
                generation += 1
                isRecording = false
                let failed = fileURL
                closeFile()
                fileURL = nil
                if let failed { try? FileManager.default.removeItem(at: failed) }
                if case RecorderError.startTimedOut = error { reloadPage(after: .startTimedOut) }
            }
            throw error
        }

        guard gen == generation else { throw CancellationError() }
        isRecording = true
    }

    /// The audio goes only to the file from here on. The live words ended with the keyboard that showed them.
    func stopStreaming() { onPCM = nil }

    /// Stops capture, flushes the last chunk and finalizes the WAV. Returns nil if there is
    /// nothing to hand back. Safe to call once; a second call while a stop is pending returns nil.
    public func finish() async -> CaptureSummary? {
        guard let url = fileURL else { return nil }
        closeOpenMute()
        if lostMidRecording {
            // The web process died mid-capture. The file was finalized then; hand back what exists.
            lostMidRecording = false
            return conclude(url: url, complete: false)
        }
        guard isRecording, let webView, fileHandle != nil, stopContinuation == nil else {
            // A start that never began recording: discard its file.
            if !isRecording, fileHandle != nil, stopContinuation == nil { cancel() }
            return nil
        }

        let gen = generation
        let flushed = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            stopContinuation = cont
            stopTimeout?.cancel()
            stopTimeout = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                self?.resumeStop(flushed: false)
            }
            webView.evaluateJavaScript("stopMic(\(gen))", completionHandler: nil)
        }

        // cancel() or a web process death may have ended this capture while we waited.
        if lostMidRecording {
            lostMidRecording = false
            return conclude(url: url, complete: false)
        }
        guard fileURL == url else { return nil }
        isRecording = false
        closeFile()
        return conclude(url: url, complete: flushed && !writeFailed)
    }

    /// Ends a running capture at once and keeps the audio written so far. For when there is no time
    /// to wait for the page's last chunk: the keyboard is hiding, the person cancelled, or the mic was taken away.
    /// Returns nil, discarding the file, when the mic had not started.
    func finishNow() -> CaptureSummary? {
        guard let url = fileURL, isRecording || lostMidRecording else {
            cancel()
            return nil
        }
        closeOpenMute()
        // `finish()` may be waiting for the page. It then finds that the file is taken and returns nil.
        resumeStop(flushed: false)
        if !lostMidRecording { webView?.evaluateJavaScript("stopMic(\(generation))", completionHandler: nil) }
        generation += 1
        isRecording = false
        closeFile()
        defer { lostMidRecording = false }
        return conclude(url: url, complete: false)
    }

    /// A mute still open at stop never got its unmute event: it still interrupted the capture.
    private func closeOpenMute() {
        guard let since = muteStartedAt else { return }
        let ms = Int(Date().timeIntervalSince(since) * 1000)
        if WebMicDecisions.muteInterrupts(durationMS: ms) { interrupted = true }
        if WebMicDecisions.muteNeedsReview(durationMS: ms) { shortMute = true }
    }

    public func cancel() {
        let active = isRecording || fileHandle != nil || startContinuation != nil
            || stopContinuation != nil || fileURL != nil || lostMidRecording || !readyWaiters.isEmpty
        guard active else { return }
        let old = generation
        generation += 1
        // A start still waiting for the page resumes now, sees the new generation, and throws CancellationError.
        // Without this it would create the WAV and open the mic after the user had cancelled.
        resumeReadyWaiters()
        if !lostMidRecording {
            webView?.evaluateJavaScript("stopMic(\(old))", completionHandler: nil)
        }
        isRecording = false
        settleStart(CancellationError())
        resumeStop(flushed: false)
        let url = fileURL
        fileURL = nil
        lostMidRecording = false
        closeFile()
        if let url { try? FileManager.default.removeItem(at: url) }
    }

    private func conclude(url: URL, complete: Bool) -> CaptureSummary {
        let wall = Date().timeIntervalSince(startedAt)
        let seconds = Double(bytesWritten) / 2.0 / 16_000.0
        let summary = CaptureSummary(
            url: url,
            seconds: seconds,
            peak: peak,
            speechSeconds: WebMicDecisions.speechSeconds(chunkRMS: chunkRMS).seconds,
            complete: complete && !shortMute,
            interrupted: wasInterrupted
        )
        writeStats(wall: wall, audio: seconds, complete: complete && !shortMute)
        fileURL = nil
        return summary
    }

    /// Resumes the pending start exactly once. With `gen`, only if it is still the current generation.
    private func settleStart(_ error: Error?, gen: Int? = nil) {
        if let gen, gen != generation { return }
        startTimeout?.cancel()
        startTimeout = nil
        guard let cont = startContinuation else { return }
        startContinuation = nil
        if let error { cont.resume(throwing: error) } else { cont.resume() }
    }

    /// Resumes the pending stop exactly once.
    private func resumeStop(flushed: Bool) {
        stopTimeout?.cancel()
        stopTimeout = nil
        guard let cont = stopContinuation else { return }
        stopContinuation = nil
        cont.resume(returning: flushed)
    }

    private func resumeReadyWaiters() {
        readyTimeout?.cancel()
        readyTimeout = nil
        let waiters = readyWaiters
        readyWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// Patches the WAV header to the bytes actually written, then closes the file.
    private func closeFile() {
        guard let handle = fileHandle else { return }
        do {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: Self.wavHeader(dataBytes: bytesWritten))
        } catch {
            writeFailed = true
        }
        try? handle.close()
        fileHandle = nil
        onPCM = nil
        inputLevel = 0
    }

    private func appendChunk(_ data: Data) {
        let now = Date()
        if let last = lastChunkAt { maxGapMS = max(maxGapMS, Int(now.timeIntervalSince(last) * 1000)) }
        lastChunkAt = now
        if firstChunkAt == nil { firstChunkAt = now }
        chunkCount += 1
        // Count bytes only after a successful write, so the header never claims unwritten audio.
        if let handle = fileHandle, !writeFailed {
            do {
                try handle.write(contentsOf: data)
                bytesWritten += data.count
            } catch {
                writeFailed = true
            }
        }
        var chunkPeak: Int16 = 0
        var sumSquares = 0.0
        var sampleCount = 0
        data.withUnsafeBytes { raw in
            // loadUnaligned: a Data slice may not be 2-byte aligned.
            var offset = 0
            while offset + 1 < raw.count {
                let s = raw.loadUnaligned(fromByteOffset: offset, as: Int16.self)
                offset += 2
                let m = s == Int16.min ? Int16.max : abs(s)
                if m > chunkPeak { chunkPeak = m }
                let v = Double(s) / 32_768.0
                sumSquares += v * v
                sampleCount += 1
            }
        }
        if sampleCount > 0 {
            chunkRMS.append((sumSquares / Double(sampleCount)).squareRoot())
        }
        let level = Float(chunkPeak) / Float(Int16.max)
        inputLevel = level
        if level > 0 { lastSoundAt = now }
        peak = max(peak, level)
        onPCM?(data)
    }

    /// Records a capture event from the page. Muted or suspended audio is not speech.
    private func handleEvent(_ name: String) {
        let now = Date()
        switch name {
        case "mute", "muted":
            if muteStartedAt == nil {
                muteStartedAt = now
                muteCount += 1
            }
            if let since = muteStartedAt, WebMicDecisions.muteInterrupts(durationMS: Int(now.timeIntervalSince(since) * 1000)) {
                interrupted = true
            }
        case "unmute":
            if let since = muteStartedAt {
                let ms = Int(now.timeIntervalSince(since) * 1000)
                mutedMS += ms
                if WebMicDecisions.muteInterrupts(durationMS: ms) { interrupted = true }
                if WebMicDecisions.muteNeedsReview(durationMS: ms) { shortMute = true }
            }
            muteStartedAt = nil
        case "ended":
            endedCount += 1
            interrupted = true
        case "ctx:suspended", "ctx:closed", "ctx:interrupted":
            suspendCount += 1
            interrupted = true
        default:
            break
        }
    }

    // MARK: WebKit delegates

    public func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        // Only the microphone, and only for the local page this recorder loads.
        let ours = origin.host == "localhost" && origin.protocol == "https" && type == .microphone
        decisionHandler(ours ? .grant : .deny)
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard isCurrent(navigation) else { return }
        pageLoading = false
        pageReady = true
        failedLoads = 0
        resumeReadyWaiters()
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadFailed(navigation)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadFailed(navigation)
    }

    /// Loading the page again cancels the load before it, which also reports a failure.
    private func isCurrent(_ navigation: WKNavigation?) -> Bool {
        pageLoad == nil || navigation == nil || navigation === pageLoad
    }

    private func loadFailed(_ navigation: WKNavigation?) {
        guard isCurrent(navigation) else { return }
        pageLoading = false
        pageReady = false
        failedLoads += 1
        reloadPage(after: .loadFailed)
        // A start waiting for the page keeps waiting while it loads again.
        if !pageLoading { resumeReadyWaiters() }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        pageReady = false
        settleStart(RecorderError.denied("web audio process ended"))
        if fileHandle != nil || isRecording {
            // The capture is lost, but the audio written so far is valid. Patch the header now
            // and keep the file for the owner to collect through finish() or discard.
            interrupted = true
            lostMidRecording = true
            isRecording = false
            closeFile()
            resumeStop(flushed: false)
        }
        // A start waiting for the page keeps waiting while it loads again, for its 6 seconds.
        loadPage()
    }

    public func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        // Messages from a superseded session (an earlier start, or a stop from before a cancel) are ignored.
        guard (body["gen"] as? Int) == generation else { return }
        switch kind {
        case "started":
            startNote = (body["text"] as? String) ?? ""
            microphoneName = (body["mic"] as? String) ?? ""
            settleStart(nil)
        case "error":
            settleStart(RecorderError.denied((body["text"] as? String) ?? "unknown"))
        case "pcm":
            if let b64 = body["b64"] as? String, let data = Data(base64Encoded: b64), !data.isEmpty {
                appendChunk(data)
            }
        case "event":
            if let name = body["name"] as? String { handleEvent(name) }
        case "stopped":
            resumeStop(flushed: (body["flushed"] as? Bool) ?? false)
        default:
            break
        }
    }

    /// Content-free capture health for the last dictation: audio seconds received versus
    /// wall-clock seconds shows dropped audio; the largest gap shows stalls; the flags show
    /// whether the capture was complete or interrupted.
    private func writeStats(wall: Double, audio: Double, complete: Bool) {
        let speech = WebMicDecisions.speechSeconds(chunkRMS: chunkRMS)
        guard let container = AppGroup.containerURL() else { return }
        let dir = container.appendingPathComponent("Library/Caches", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload: [String: Any] = [
            "at": ISO8601DateFormatter().string(from: Date()),
            "wallSeconds": (wall * 100).rounded() / 100,
            "audioSeconds": (audio * 100).rounded() / 100,
            "speechSeconds": (speech.seconds * 100).rounded() / 100,
            "speechThreshold": speech.threshold,
            "noiseRMS": speech.noise,
            "coverage": wall > 0 ? (audio / wall * 1000).rounded() / 1000 : 0,
            "chunks": chunkCount,
            "maxGapMS": maxGapMS,
            "peak": Double(peak),
            "complete": complete,
            "interrupted": wasInterrupted,
            "writeFailed": writeFailed,
            "mutes": muteCount,
            "mutedMS": mutedMS,
            "endedTracks": endedCount,
            "suspensions": suspendCount,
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

    private static var html: String { WebMicScripts.page }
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
