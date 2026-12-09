#if os(iOS)
import Foundation
import UIKit
import Observation
import PersonalFlowContracts

/// Direct in-keyboard dictation: records through `WebMicRecorder` (a hidden WKWebView's
/// getUserMedia, because iOS refuses AVAudioSession in keyboards) and streams straight to
/// Deepgram / OpenAI, then polishes, with no app switching and no always-on microphone.
@MainActor
@Observable
public final class KeyboardDictation {

    public enum Phase: Equatable, Sendable {
        case asleep
        case warmIdle
        case recording
        case processing
        case ready(Ready)
        case failed(message: String)

        public struct Ready: Equatable, Sendable {
            public let text: String
            public let rawText: String
            public var mayAutoInsert: Bool
        }

        public var isBusy: Bool {
            switch self {
            case .recording, .processing: return true
            default: return false
            }
        }
    }

    public enum Blocker: Equatable, Sendable {
        case fullAccessOff
        case appGroupUnavailable(String)
        case notProvisioned

        public var message: String {
            switch self {
            case .fullAccessOff:
                return "Turn on Full Access in Settings › Personal Flow"
            case .appGroupUnavailable:
                return "Shared storage unavailable"
            case .notProvisioned:
                return "Open Personal Flow to finish setup (keys or QR)"
            }
        }
    }

    public private(set) var phase: Phase = .warmIdle
    public private(set) var blocker: Blocker?
    public private(set) var activeToneID: String = "auto"
    public private(set) var recordedSeconds: Double = 0
    public private(set) var inputLevel: Float = 0
    public private(set) var isMicrophoneReady = false
    public private(set) var partialTranscript: String = ""
    public private(set) var sessionExpiresAt: Date?
    public private(set) var memory: MemoryProbe = .current()
    public private(set) var lastInsertedUndoInfo: (insertedText: String, rawText: String)?

    private let hasFullAccess: Bool
    private let appGroupProbe: AppGroup.Probe
    private let container: URL?
    private let credentials: KeychainVault
    private let database: FlowDatabase?
    private let coordinator: DictationCoordinator?
    private let recorder = WebMicRecorder()
    /// A capture that never reaches this much speech (in seconds) is treated as silence.
    static let minimumSpeechSeconds: Double = 0.25
    /// Processing that has not produced a result by this point is failed, so the keyboard can never wedge.
    static let processingDeadline: Duration = .seconds(120)

    private var activeRequestID: String?
    private var activeAudioURL: URL?
    private var activeStreamer: (any RealtimeTranscriptionStreamer)?
    /// Text around the cursor when dictation started, for recognition and polish.
    private var activeContext: FieldContext?
    private var startTask: Task<Void, Never>?
    private var processingTask: Task<Void, Never>?
    /// The streamer handed to the in-flight processing. Kept so cancelDictation() can close its socket.
    private var processingStreamer: (any RealtimeTranscriptionStreamer)?
    private var processingWatchdog: Task<Void, Never>?
    private var meterTimer: Timer?
    private var hasProvisionedKey = false
    private var revisionAtStart = 0
    private let documentRevision: @MainActor () -> Int

    func swipeVocabulary() -> [String] {
        database?.listVocabulary().map(\.correct) ?? []
    }

    public init(
        instanceID: UUID = UUID(),
        hasFullAccess: Bool,
        appGroup: AppGroup.Probe,
        credentials: KeychainVault = KeychainVault(),
        documentRevision: @escaping @MainActor () -> Int
    ) {
        _ = instanceID
        self.hasFullAccess = hasFullAccess
        self.appGroupProbe = appGroup
        self.credentials = credentials
        self.documentRevision = documentRevision
        self.container = appGroup.isUsable ? AppGroup.containerURL() : nil
        self.database = appGroup.isUsable ? (try? FlowDatabase.defaultDatabase()) : nil
        self.coordinator = database.map { DictationCoordinator(database: $0, vault: credentials) }

        if let savedTone = database?.getSetting("ios_active_tone_id"), !savedTone.isEmpty {
            self.activeToneID = savedTone
        }

        if !hasFullAccess {
            blocker = .fullAccessOff
        } else if !appGroup.isUsable {
            blocker = .appGroupUnavailable(appGroup.detail ?? appGroup.availability.rawValue)
        } else if !credentials.loadConfig().hasAnyTranscriptionKey {
            blocker = .notProvisioned
        } else {
            hasProvisionedKey = true
        }

        writeKeyboardDiagnostics()

        DarwinNotification.envelopeUpdated.observe { [weak self] in
            Task { @MainActor in
                self?.refreshProvisionedCache()
            }
        }
    }

    /// The keyboard's view hosts the hidden web view that does the capturing.
    public func attachMicHost(_ view: UIView) {
        recorder.attach(to: view)
    }

    /// Called when the keyboard disappears. A capture in progress is discarded. A transcription
    /// already in flight is left running, so its result is delivered when the keyboard returns
    /// (the auto-insert check rejects it if the document changed), and a phase is never stranded.
    public func stopObserving() {
        startTask?.cancel()
        startTask = nil
        meterTimer?.invalidate()
        meterTimer = nil
        guard phase == .recording else { return }
        activeStreamer?.cancel()
        activeStreamer = nil
        activeRequestID = nil
        activeAudioURL = nil
        recorder.cancel()
        partialTranscript = ""
        inputLevel = 0
        recordedSeconds = 0
        isMicrophoneReady = false
        phase = .warmIdle
    }

    public func canAutoInsertNow() -> Bool {
        documentRevision() == revisionAtStart
    }

    public func refreshFromHost() {
        memory = .current()
        refreshProvisionedCache()
    }

    private func refreshProvisionedCache() {
        hasProvisionedKey = credentials.loadConfig().hasAnyTranscriptionKey
        if !hasFullAccess {
            blocker = .fullAccessOff
        } else if !appGroupProbe.isUsable {
            blocker = .appGroupUnavailable(appGroupProbe.detail ?? appGroupProbe.availability.rawValue)
        } else if !hasProvisionedKey {
            blocker = .notProvisioned
        } else {
            blocker = nil
        }
    }

    public func startDictation(context: FieldContext? = nil) {
        refreshProvisionedCache()
        guard blocker == nil, !phase.isBusy else { return }
        // An undelivered result stays visible until the user inserts or dismisses it.
        if case .ready = phase { return }
        guard let database, let coordinator else {
            phase = .failed(message: "Shared storage unavailable.")
            return
        }

        let reqID = UUID().uuidString.lowercased()
        let audioURL = database.recordingsDirectory.appendingPathComponent("\(reqID).wav")
        activeRequestID = reqID
        activeAudioURL = audioURL
        activeContext = context
        revisionAtStart = documentRevision()
        lastInsertedUndoInfo = nil
        partialTranscript = ""
        recordedSeconds = 0
        inputLevel = 0
        isMicrophoneReady = false
        phase = .recording

        startTask?.cancel()
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard !Task.isCancelled, self.activeRequestID == reqID else { return }

            let streamer = coordinator.startStreamingSession(context: context) { [weak self] partial in
                Task { @MainActor in
                    guard let self, self.activeRequestID == reqID else { return }
                    self.partialTranscript = partial
                }
            }
            self.activeStreamer = streamer

            do {
                try await self.recorder.start(to: audioURL) { pcmChunk in
                    streamer?.enqueuePCM16_16kHz(pcmChunk)
                }
                guard self.activeRequestID == reqID else {
                    // Cancelling the old request already stopped its recorder generation.
                    streamer?.cancel()
                    return
                }
            } catch {
                // A start that was cancelled (Done or dismiss) or superseded must not overwrite the current request.
                streamer?.cancel()
                if error is CancellationError { return }
                guard self.activeRequestID == reqID else { return }
                self.activeStreamer = nil
                self.recorder.cancel()
                self.activeRequestID = nil
                self.activeAudioURL = nil
                self.phase = .failed(message: "Mic start failed: \(error.localizedDescription)")
                return
            }

            let startedAt = Date()
            self.isMicrophoneReady = true
            self.meterTimer?.invalidate()
            let t = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.phase == .recording, self.activeRequestID == reqID else { return }
                    if self.recorder.wasInterrupted {
                        self.abandonInterruptedCapture(reqID: reqID)
                        return
                    }
                    self.inputLevel = self.recorder.inputLevel
                    self.recordedSeconds = Date().timeIntervalSince(startedAt)
                    // The cap ends the capture through the Done path, so the audio so far is still transcribed.
                    if DictationLimits.reachedCap(elapsed: self.recordedSeconds) {
                        self.stopDictation()
                    }
                }
            }
            RunLoop.main.add(t, forMode: .common)
            self.meterTimer = t
        }
    }

    /// The mic was lost or muted during capture: discard it, say so, and never paste a partial.
    private func abandonInterruptedCapture(reqID: String) {
        guard activeRequestID == reqID else { return }
        meterTimer?.invalidate()
        meterTimer = nil
        startTask?.cancel()
        startTask = nil
        activeStreamer?.cancel()
        activeStreamer = nil
        recorder.cancel(recordStats: true)
        activeRequestID = nil
        activeAudioURL = nil
        partialTranscript = ""
        inputLevel = 0
        isMicrophoneReady = false
        phase = .failed(message: "The mic was interrupted. Nothing was pasted.")
    }

    public func stopDictation() {
        guard phase == .recording, isMicrophoneReady, let reqID = activeRequestID else { return }
        // Idempotent: the length cap and a Done tap can both call this. A second call must not
        // cancel the first stop's processing task (which would delete the finished WAV).
        startTask?.cancel()
        startTask = nil
        meterTimer?.invalidate()
        meterTimer = nil

        let streamer = activeStreamer
        activeStreamer = nil
        processingStreamer = streamer
        activeAudioURL = nil
        inputLevel = 0
        isMicrophoneReady = false
        phase = .processing

        let tone = activeToneID
        processingTask?.cancel()
        processingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let summary = await self.recorder.finish()
            guard !Task.isCancelled else {
                streamer?.cancel()
                if let summary { try? FileManager.default.removeItem(at: summary.url) }
                return
            }
            guard let coordinator = self.coordinator, let summary else {
                streamer?.cancel()
                self.endProcessing(reqID: reqID, phase: .failed(message: "Recording unavailable."))
                return
            }
            // An interrupted capture is never transcribed or pasted.
            if summary.interrupted {
                streamer?.cancel()
                try? FileManager.default.removeItem(at: summary.url)
                self.endProcessing(reqID: reqID, phase: .failed(message: "The mic was interrupted. Nothing was pasted."))
                return
            }
            // Silence guard: never send silence on, or a transcriber may invent text. Judged by
            // speech duration (frames above a noise floor), not one loud sample.
            if summary.seconds < 0.3 || summary.speechSeconds < Self.minimumSpeechSeconds {
                streamer?.cancel()
                try? FileManager.default.removeItem(at: summary.url)
                self.endProcessing(reqID: reqID, phase: .failed(message: summary.seconds < 0.3
                    ? "The mic didn't pick up any audio. Nothing was pasted."
                    : "Didn't hear any speech. Nothing was pasted."))
                return
            }
            let audioURL = summary.url
            let durationMS = max(200, Int(summary.seconds * 1000))
            do {
                let res = try await coordinator.processRecording(
                    requestID: reqID,
                    audioURL: audioURL,
                    source: .iPhoneKeyboard,
                    durationMS: durationMS,
                    context: self.activeContext,
                    toneOverrideID: tone,
                    saveToNotes: false,
                    activeStreamer: streamer
                )
                guard !Task.isCancelled else { return }
                // A capture cut short (not acknowledged, or a write failed) is shown, not auto-pasted.
                let mayAuto = self.canAutoInsertNow() && summary.complete
                self.endProcessing(reqID: reqID, phase: .ready(.init(text: res.text, rawText: res.rawText, mayAutoInsert: mayAuto)))
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.endProcessing(reqID: reqID, phase: .failed(message: error.localizedDescription))
            }
        }

        // Watchdog: a transcription that never answers must not leave the keyboard busy forever.
        processingWatchdog?.cancel()
        processingWatchdog = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: Self.processingDeadline) } catch { return }
            guard let self, self.activeRequestID == reqID, self.phase == .processing else { return }
            self.processingTask?.cancel()
            self.endProcessing(reqID: reqID, phase: .failed(message: "Transcription took too long. Check History."))
        }
    }

    /// Ends one request's processing with a terminal phase. Ignores a request that was already superseded.
    private func endProcessing(reqID: String, phase next: Phase) {
        guard activeRequestID == reqID else { return }
        processingWatchdog?.cancel()
        processingWatchdog = nil
        processingStreamer = nil
        activeRequestID = nil
        partialTranscript = ""
        phase = next
    }

    public func cancelDictation() {
        startTask?.cancel()
        startTask = nil
        processingTask?.cancel()
        processingTask = nil
        processingWatchdog?.cancel()
        processingWatchdog = nil
        // The processing task moved the streamer out of activeStreamer, so cancel it explicitly as well.
        processingStreamer?.cancel()
        processingStreamer = nil
        meterTimer?.invalidate()
        meterTimer = nil
        activeStreamer?.cancel()
        activeStreamer = nil
        activeRequestID = nil
        activeAudioURL = nil
        recorder.cancel()
        partialTranscript = ""
        inputLevel = 0
        recordedSeconds = 0
        isMicrophoneReady = false
        phase = .warmIdle
    }

    public func setTone(_ toneID: String) {
        activeToneID = toneID
        try? database?.setSettings(["ios_active_tone_id": toneID])
    }

    public func markInserted(text: String, rawText: String) {
        lastInsertedUndoInfo = (text, rawText)
        phase = .warmIdle
    }

    /// The result could not be placed automatically (wrong field, or the field changed).
    /// Keep it on screen with an explicit Insert, instead of leaving it invisible.
    public func keepResultForManualInsert() {
        guard case .ready(var ready) = phase, ready.mayAutoInsert else { return }
        ready.mayAutoInsert = false
        phase = .ready(ready)
    }

    public func clearUndoBanner() {
        lastInsertedUndoInfo = nil
    }

    public func dismissResult() {
        phase = .warmIdle
    }

    private func writeKeyboardDiagnostics() {
        guard let container else { return }
        let payload = KeyboardStatePayload(
            hasFullAccess: hasFullAccess,
            appGroupUsable: appGroupProbe.isUsable,
            canReadCredentials: credentials.loadConfig().hasAnyTranscriptionKey,
            seenAt: Date(),
            memoryUsedMB: memory.physFootprintMB,
            memoryAvailableMB: memory.availableMB ?? 0
        )
        let envelope = Envelope(
            kind: .keyboardState,
            requestID: nil,
            createdAt: Date(),
            expiresAt: Date().addingTimeInterval(300),
            owner: Owner(keyboardInstanceID: UUID(), generation: 1),
            payload: payload
        )
        try? AppGroupIO.write(envelope, to: AppGroup.keyboardStateURL(container: container))
    }
}
#endif
