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
                return "Open Personal Flow to scan your Mac QR or add API keys"
            }
        }
    }

    public private(set) var phase: Phase = .warmIdle
    public private(set) var blocker: Blocker?
    public private(set) var activeToneID: String = "auto"
    public private(set) var recordedSeconds: Double = 0
    public private(set) var inputLevel: Float = 0
    public private(set) var partialTranscript: String = ""
    public private(set) var sessionExpiresAt: Date?
    public private(set) var memory: MemoryProbe = .current()
    public private(set) var lastInsertedUndoInfo: (insertedText: String, rawText: String)?

    public var isSessionWarm: Bool {
        blocker == nil
    }

    private let hasFullAccess: Bool
    private let appGroupProbe: AppGroup.Probe
    private let container: URL?
    private let credentials: KeychainVault
    private let database: FlowDatabase?
    private let coordinator: DictationCoordinator?
    private let recorder = WebMicRecorder()
    /// Peak below this for a whole recording is silence: paste nothing.
    static let silencePeakThreshold: Float = 0.01

    private var activeRequestID: String?
    private var activeAudioURL: URL?
    private var activeStreamer: (any RealtimeTranscriptionStreamer)?
    private var startTask: Task<Void, Never>?
    private var processingTask: Task<Void, Never>?
    private var meterTimer: Timer?
    private var recordingStartedAt: Date?
    private var hasProvisionedKey = false
    private var revisionAtStart = 0
    private let documentRevision: @MainActor () -> Int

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

    public func stopObserving() {
        startTask?.cancel()
        startTask = nil
        processingTask?.cancel()
        processingTask = nil
        meterTimer?.invalidate()
        meterTimer = nil
        activeStreamer?.cancel()
        activeStreamer = nil
        recorder.cancel()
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

    public func startDictation() {
        refreshProvisionedCache()
        guard blocker == nil, !phase.isBusy else { return }
        guard let database, let coordinator else {
            phase = .failed(message: "Shared storage unavailable.")
            return
        }

        let reqID = UUID().uuidString.lowercased()
        let audioURL = database.recordingsDirectory.appendingPathComponent("\(reqID).wav")
        activeRequestID = reqID
        activeAudioURL = audioURL
        revisionAtStart = documentRevision()
        lastInsertedUndoInfo = nil
        partialTranscript = ""
        recordedSeconds = 0
        inputLevel = 0
        phase = .recording

        startTask?.cancel()
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            guard !Task.isCancelled, self.activeRequestID == reqID else { return }

            let streamer = coordinator.startStreamingSession { [weak self] partial in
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
                guard self.activeRequestID == reqID else { self.recorder.cancel(); return }
            } catch {
                streamer?.cancel()
                self.activeStreamer = nil
                self.recorder.cancel()
                self.activeRequestID = nil
                self.activeAudioURL = nil
                self.phase = .failed(message: "Mic start failed: \(error.localizedDescription)")
                return
            }

            let startedAt = Date()
            self.recordingStartedAt = startedAt
            self.meterTimer?.invalidate()
            let t = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.phase == .recording else { return }
                    self.inputLevel = self.recorder.inputLevel
                    self.recordedSeconds = Date().timeIntervalSince(startedAt)
                }
            }
            RunLoop.main.add(t, forMode: .common)
            self.meterTimer = t
        }
    }

    public func stopDictation() {
        guard let reqID = activeRequestID else { return }
        startTask?.cancel()
        startTask = nil
        meterTimer?.invalidate()
        meterTimer = nil

        let streamer = activeStreamer
        activeStreamer = nil
        activeAudioURL = nil
        inputLevel = 0
        phase = .processing

        let tone = activeToneID
        processingTask?.cancel()
        processingTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let summary = await self.recorder.finish()
            guard let coordinator = self.coordinator, let summary else {
                streamer?.cancel()
                self.activeRequestID = nil
                self.phase = .failed(message: "Recording unavailable.")
                return
            }
            // Silence guard: never send silence on, or a transcriber may invent text.
            if summary.seconds < 0.3 || summary.peak < Self.silencePeakThreshold {
                streamer?.cancel()
                try? FileManager.default.removeItem(at: summary.url)
                self.activeRequestID = nil
                self.partialTranscript = ""
                self.phase = .failed(message: summary.seconds < 0.3
                    ? "The mic didn't pick up any audio. Nothing was pasted."
                    : "Didn't hear any speech. Nothing was pasted.")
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
                    toneOverrideID: tone,
                    saveToNotes: false,
                    activeStreamer: streamer
                )
                guard !Task.isCancelled else { return }
                self.activeRequestID = nil
                self.partialTranscript = ""
                let mayAuto = self.canAutoInsertNow()
                self.phase = .ready(.init(text: res.text, rawText: res.rawText, mayAutoInsert: mayAuto))
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.activeRequestID = nil
                self.partialTranscript = ""
                self.phase = .failed(message: error.localizedDescription)
            }
        }
    }

    public func cancelDictation() {
        startTask?.cancel()
        startTask = nil
        processingTask?.cancel()
        processingTask = nil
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
