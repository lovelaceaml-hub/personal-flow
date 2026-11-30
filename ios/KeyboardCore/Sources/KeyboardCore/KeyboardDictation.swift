#if os(iOS)
import Foundation
import Observation
import PersonalFlowContracts

/// Thin extension-safe client that coordinates inline dictation with `SessionHost`
/// over the App Group container + Darwin notifications (no AVAudioEngine inside the extension).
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

    public private(set) var phase: Phase = .asleep
    public private(set) var blocker: Blocker?
    public private(set) var activeToneID: String = "auto"
    public private(set) var recordedSeconds: Double = 0
    public private(set) var inputLevel: Float = 0
    public private(set) var partialTranscript: String = ""
    public private(set) var sessionExpiresAt: Date?
    public private(set) var memory: MemoryProbe = .current()
    public private(set) var lastInsertedUndoInfo: (insertedText: String, rawText: String)?

    public var isSessionWarm: Bool {
        guard let exp = sessionExpiresAt, exp > Date() else { return false }
        return phase != .asleep
    }

    private let hasFullAccess: Bool
    private let appGroupProbe: AppGroup.Probe
    private let container: URL?
    private let credentials: KeychainVault
    private var pollTimer: Timer?
    private var activeRequestID: String?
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

        if !hasFullAccess {
            blocker = .fullAccessOff
        } else if !appGroup.isUsable {
            blocker = .appGroupUnavailable(appGroup.detail ?? appGroup.availability.rawValue)
        } else if !credentials.loadConfig().hasASRKey {
            blocker = .notProvisioned
        }

        writeKeyboardDiagnostics()
        refreshFromHost()

        DarwinNotification.envelopeUpdated.observe { [weak self] in
            Task { @MainActor in
                self?.refreshFromHost()
            }
        }

        let t = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshFromHost()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        self.pollTimer = t
    }

    public func refreshFromHost() {
        memory = .current()
        if hasFullAccess && appGroupProbe.isUsable && credentials.loadConfig().hasASRKey {
            blocker = nil
        }
        guard let container else { return }
        let url = container.appendingPathComponent("flow-session-v2.json", isDirectory: false)
        guard let data = try? Data(contentsOf: url),
              let snap = try? ContractCoding.decoder.decode(KeyboardSessionSnapshot.self, from: data) else {
            return
        }

        activeToneID = snap.activeToneID
        inputLevel = snap.inputLevel
        recordedSeconds = snap.elapsedSeconds
        partialTranscript = snap.partialTranscript ?? ""
        sessionExpiresAt = snap.sessionExpiresAt

        guard snap.isSessionWarm else {
            if !phase.isBusy { phase = .asleep }
            return
        }

        switch snap.phase {
        case .asleep:
            phase = .asleep
        case .warmIdle:
            if case .ready = phase { break }
            phase = .warmIdle
        case .recording:
            phase = .recording
        case .processing:
            phase = .processing
        case .ready:
            if let reqID = snap.requestID, reqID == activeRequestID,
               let text = snap.resultText, !text.isEmpty {
                let raw = snap.rawText ?? text
                let mayAuto = documentRevision() == revisionAtStart
                phase = .ready(.init(text: text, rawText: raw, mayAutoInsert: mayAuto))
                activeRequestID = nil
            } else if case .ready = phase {
                break
            } else {
                phase = .warmIdle
            }
        case .failed:
            if let reqID = snap.requestID, reqID == activeRequestID {
                phase = .failed(message: snap.errorMessage ?? "Saved offline for retry.")
                activeRequestID = nil
            }
        }
    }

    public func startDictation() {
        guard blocker == nil, isSessionWarm else { return }
        let reqID = UUID().uuidString.lowercased()
        activeRequestID = reqID
        revisionAtStart = documentRevision()
        lastInsertedUndoInfo = nil
        phase = .recording
        recordedSeconds = 0
        sendCommand(KeyboardCommandEnvelope(action: .startRecording, requestID: reqID, toneID: activeToneID))
    }

    public func stopDictation() {
        guard let reqID = activeRequestID else { return }
        phase = .processing
        sendCommand(KeyboardCommandEnvelope(action: .stopRecording, requestID: reqID, toneID: activeToneID))
    }

    public func cancelDictation() {
        let reqID = activeRequestID
        activeRequestID = nil
        phase = isSessionWarm ? .warmIdle : .asleep
        sendCommand(KeyboardCommandEnvelope(action: .cancelRecording, requestID: reqID))
    }

    public func setTone(_ toneID: String) {
        activeToneID = toneID
        sendCommand(KeyboardCommandEnvelope(action: .setTone, toneID: toneID))
    }

    public func markInserted(text: String, rawText: String) {
        lastInsertedUndoInfo = (text, rawText)
        phase = isSessionWarm ? .warmIdle : .asleep
    }

    public func clearUndoBanner() {
        lastInsertedUndoInfo = nil
    }

    public func dismissResult() {
        phase = isSessionWarm ? .warmIdle : .asleep
    }

    private func sendCommand(_ cmd: KeyboardCommandEnvelope) {
        guard let container else { return }
        let url = container.appendingPathComponent("flow-keyboard-cmd.json", isDirectory: false)
        if let data = try? ContractCoding.encoder.encode(cmd) {
            try? AppGroupIO.writeAtomically(data, to: url)
            DarwinNotification.recordStart.post()
        }
    }

    private func writeKeyboardDiagnostics() {
        guard let container else { return }
        let payload = KeyboardStatePayload(
            hasFullAccess: hasFullAccess,
            appGroupUsable: appGroupProbe.isUsable,
            canReadCredentials: credentials.loadConfig().hasASRKey,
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
