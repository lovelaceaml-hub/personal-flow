import Foundation
import PersonalFlowContracts
import Observation

/// The keyboard's half of the App Group command protocol.
///
/// **No longer on the dictation path.** Phase 3B made the keyboard record and upload for
/// itself (`KeyboardDictation`), because this design — write a command, wait for the app to
/// answer — required the app to be open first, and "It just says to open it up to start a
/// session" was Anthony's whole complaint.
///
/// It is kept, rather than deleted, because `SessionHost` still implements the other side
/// of this protocol for the app's own dictation, the golden fixtures and
/// `InsertPolicyTests` still pin its semantics, and Phase 6's "Command Mode on iPhone"
/// would need a keyboard→app channel again. Nothing in the shipping keyboard constructs it
/// today; if that is still true when Phase 6 is decided against, delete it then rather than
/// letting it rot as scenery.
///
/// It writes command files, waits for the app's result, and decides what may be inserted.
/// It never loads ML and never talks to the network.
@MainActor
@Observable
public final class KeyboardSession {

    public enum Status: Equatable, Sendable {
        case idle
        case noFullAccess
        case appGroupUnavailable(String)
        case waitingForHost          // command written, waiting for the app to answer
        case recording
        /// The app has the audio and is talking to the Mac. A separate state because it is
        /// the one that can legitimately take many seconds — a cold model load on the Mac
        /// was measured at ~15 s — and a spinner that says "starting" for fifteen seconds
        /// reads as broken.
        case uploading
        case deadSession             // honest: "Open Personal Flow to start a session"
        case resultReady(Result)
        case failed(String)

        /// Carries the request id so the ack names the dictation it is acknowledging, and
        /// `isPolished` so an on-device fallback can be shown as the lesser thing it is
        /// rather than passed off as a finished dictation.
        public struct Result: Equatable, Sendable {
            public let requestID: UUID
            public let text: String
            public let autoInserted: Bool
            public let isPolished: Bool

            public init(requestID: UUID, text: String, autoInserted: Bool, isPolished: Bool) {
                self.requestID = requestID
                self.text = text
                self.autoInserted = autoInserted
                self.isPolished = isPolished
            }
        }

        /// Shown in red. Says something is wrong — it does NOT mean the mic key is dead.
        public var isBlocking: Bool {
            switch self {
            case .noFullAccess, .appGroupUnavailable, .deadSession, .failed: return true
            default: return false
            }
        }

        /// Whether tapping the mic key can start a dictation.
        ///
        /// A past failure must NOT disable it: the state a person most wants to retry from
        /// is the one that just failed. Only the two settings-level problems — no Full
        /// Access, no shared container — make the key genuinely useless, because nothing
        /// the keyboard can do will reach the app. A dead session still allows a tap: it
        /// writes a command, gets an honest refusal, and says so again. (Found by the
        /// Phase 3 review: `.failed` used to brick the key for the life of the instance.)
        public var allowsDictation: Bool {
            switch self {
            case .noFullAccess, .appGroupUnavailable: return false
            default: return !isBusy
            }
        }

        /// True while the app owes us an answer — the mic key must not start a second
        /// dictation on top of one already in flight.
        public var isBusy: Bool {
            switch self {
            case .waitingForHost, .recording, .uploading: return true
            default: return false
            }
        }
    }

    /// Identifies THIS instance of the keyboard. iOS creates a fresh extension instance
    /// per host app (and after a jettison), so a result addressed to an older instance
    /// must never auto-insert.
    public let instanceID = UUID()
    public private(set) var generation = 0

    public private(set) var status: Status = .idle
    public private(set) var hostState: HostState?
    public private(set) var memory: MemoryProbe = .current()
    public private(set) var log: [String] = []
    /// Result of the one-shot "can a keyboard record?" measurement. See MicrophoneProbe —
    /// it decides whether the open-the-app-first ceremony is necessary or merely inherited.
    public private(set) var micProbe: MicrophoneProbe?

    private var sequence = 0
    private var awaitingRequestID: UUID?
    /// The document revision at the moment this dictation started. If the field or the
    /// cursor has moved since, the text is offered on a button rather than typed in.
    private var awaitingDocumentRevision = 0
    private var ackDeadline: Date?
    private var pollTimer: Timer?
    private let hasFullAccess: Bool
    private let container: URL?
    private let probe: AppGroup.Probe

    /// Ack timeout from docs/CONTRACTS.md: after posting `rec.start`, wait 1.5 s for a
    /// result showing `recording`; no ack → honest dead-session UI.
    public static let ackTimeout: TimeInterval = 1.5

    /// The absolute ceiling on one dictation, however healthy everything looks. Generous
    /// because the Mac's first dictation after an idle unload was measured at ~15 s and a
    /// four-minute recording is allowed; finite because a spinner with no end is a bug.
    public static let hardCap: TimeInterval = 420

    public init(hasFullAccess: Bool) {
        self.hasFullAccess = hasFullAccess
        self.probe = AppGroup.probe()
        self.container = probe.isUsable ? AppGroup.containerURL() : nil

        if !hasFullAccess {
            // Without Full Access a keyboard extension cannot reach the shared container
            // at all. This is a setting Anthony controls, so say so plainly.
            status = .noFullAccess
            note("Full Access is off — the keyboard cannot reach the shared container.")
        } else if !probe.isUsable {
            status = .appGroupUnavailable(probe.detail ?? probe.availability.rawValue)
            note("App Group unavailable: \(probe.detail ?? probe.availability.rawValue)")
        } else {
            note("ready; instance \(instanceID.uuidString.prefix(8))")
            refreshHostState()
            observeHost()
            runMicrophoneProbeOnce()
        }
    }

    /// Runs at most once per install. It costs under a second and writes its answer into
    /// the App Group so it can be read off the device without asking Anthony to read a
    /// keyboard's status line to me.
    private func runMicrophoneProbeOnce() {
        #if os(iOS)
        if let existing = MicrophoneProbe.lastResult() {
            micProbe = existing
            return
        }
        Task { @MainActor in
            let result = await MicrophoneProbe.run()
            self.micProbe = result
            self.note(result.summary)
        }
        #endif
    }

    // MARK: - Commands

    public func startDictation() {
        guard let container else { return }
        guard hostAlive else {
            status = .deadSession
            note("host is not alive — showing dead-session state instead of pretending")
            return
        }
        generation += 1
        sequence += 1
        let requestID = UUID()
        awaitingRequestID = requestID
        awaitingDocumentRevision = documentRevision
        status = .waitingForHost

        guard write(action: .start, requestID: requestID, container: container) else { return }
        DarwinNotification.recordStart.post()

        // The notification is only a hint. If no result appears within the ack timeout we
        // tell the truth rather than spinning forever.
        schedulePolling(requestID: requestID, ackDeadline: Date().addingTimeInterval(Self.ackTimeout))
    }

    public func stopDictation() {
        guard let container, let requestID = awaitingRequestID else { return }
        sequence += 1
        guard write(action: .stop, requestID: requestID, container: container) else { return }
        DarwinNotification.recordStop.post()
        status = .waitingForHost
        // No flat deadline here. Transcription plus polish takes as long as it takes — a
        // cold Mac was measured at ~15 s — so what is watched instead is whether the app is
        // still alive and still making progress. A fixed timeout would either give up on a
        // slow but perfectly healthy dictation or wait forever on a dead one.
        schedulePolling(requestID: requestID, ackDeadline: Date().addingTimeInterval(Self.ackTimeout))
    }

    public func cancelDictation() {
        guard let container, let requestID = awaitingRequestID else { return }
        sequence += 1
        _ = write(action: .cancel, requestID: requestID, container: container)
        DarwinNotification.recordCancel.post()
        awaitingRequestID = nil
        status = .idle
        pollTimer?.invalidate()
    }

    private func write(action: CommandAction, requestID: UUID, container: URL) -> Bool {
        let now = Date()
        let envelope = Envelope(
            kind: .command,
            requestID: requestID,
            createdAt: now,
            expiresAt: now.addingTimeInterval(60),
            owner: Owner(keyboardInstanceID: instanceID, generation: generation),
            payload: CommandPayload(sequence: sequence, action: action)
        )
        do {
            try AppGroupIO.write(
                envelope,
                to: AppGroup.commandURL(container: container, sequence: sequence, envelopeID: envelope.envelopeID)
            )
            note("wrote command seq \(sequence) \(action.rawValue)")
            return true
        } catch {
            status = .failed(error.localizedDescription)
            note("FAILED to write command: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Results

    /// Waits for the app's answer.
    ///
    /// Two different failures have to be told apart. *Nothing acknowledged the command* —
    /// the app is not running, so say "Open Personal Flow" straight away, after
    /// `ackTimeout`. *The app acknowledged and is working* — then the only honest limit is
    /// whether it is still alive, which its heartbeat answers, plus an absolute cap so a
    /// wedged app cannot leave a spinner up forever.
    private func schedulePolling(requestID: UUID, ackDeadline: Date) {
        pollTimer?.invalidate()
        // Main-actor state rather than a captured `var`: a mutable capture crossing into
        // the timer's closure is a Swift 6 data race, and the compiler is right.
        self.ackDeadline = ackDeadline
        let hardCap = Date().addingTimeInterval(Self.hardCap)
        // The Timer instance is never captured by the inner Task — under Swift 6 strict
        // concurrency, sending a Timer across the actor boundary is a data race.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.memory = .current()
                self.refreshHostState()

                if self.consumeResult(requestID: requestID) {
                    self.pollTimer?.invalidate()
                    return
                }
                // Any progress state is an acknowledgement: the app has the command.
                if self.status == .recording || self.status == .uploading {
                    self.ackDeadline = .distantFuture
                }
                let now = Date()
                if now >= (self.ackDeadline ?? .distantFuture) {
                    self.finishWaiting(.deadSession, "no answer within \(Self.ackTimeout)s — dead session")
                } else if !self.hostAlive {
                    // The app died mid-dictation. The recording is still on its disk, so
                    // this is not "lost", but this keyboard is not getting an answer.
                    self.finishWaiting(.deadSession, "the app stopped answering — dead session")
                } else if now >= hardCap {
                    self.finishWaiting(
                        .failed("The Mac is taking too long. Open Personal Flow."),
                        "gave up after \(Int(Self.hardCap))s"
                    )
                }
            }
        }
        RunLoop.main.add(pollTimer!, forMode: .common)
    }

    private func finishWaiting(_ newStatus: Status, _ reason: String) {
        pollTimer?.invalidate()
        guard status.isBusy else { return }
        status = newStatus
        awaitingRequestID = nil
        note(reason)
    }

    /// Returns true when a terminal result was consumed.
    @discardableResult
    private func consumeResult(requestID: UUID) -> Bool {
        guard let container else { return false }
        let url = AppGroup.resultURL(container: container, requestID: requestID)
        guard let envelope = try? AppGroupIO.read(ResultPayload.self, from: url) else { return false }

        // Progress, not an answer. Both are reported so the mic key can show what is
        // actually happening instead of one undifferentiated spinner.
        switch envelope.payload.state {
        case "recording":
            status = .recording
            return false
        case "uploading":
            status = .uploading
            return false
        default:
            break
        }

        let decision = InsertPolicy.decide(
            result: envelope,
            identity: KeyboardIdentity(
                instanceID: instanceID, generation: generation, awaitingRequestID: awaitingRequestID,
                documentRevision: documentRevision, awaitingDocumentRevision: awaitingDocumentRevision
            )
        )
        let isPolished = envelope.payload.isPolished
        switch decision {
        case .autoInsert(let text):
            status = .resultReady(.init(requestID: requestID, text: text,
                                        autoInserted: true, isPolished: isPolished))
            note("auto-insert allowed (identity fully matched)")
        case .offerButton(let text, let reason):
            status = .resultReady(.init(requestID: requestID, text: text,
                                        autoInserted: false, isPolished: isPolished))
            note("Insert BUTTON required: \(reason.rawValue)")
        case .none(let reason):
            status = reason == .failed
                ? .failed(Self.message(for: envelope.payload.errorCode ?? envelope.payload.state))
                : .idle
            note("no insert: \(reason.rawValue)")
        }
        try? FileManager.default.removeItem(at: url)
        awaitingRequestID = nil
        return true
    }

    /// The error taxonomy is precise, and precisely useless on a keyboard's one line of
    /// status. Each code becomes the shortest sentence that tells him what to do about it;
    /// anything unrecognised falls through as the raw code, which is still better than a
    /// generic "something went wrong" that hides which code it was.
    nonisolated static func message(for code: String) -> String {
        switch code {
        case "microphone_denied": return "Turn on the microphone in Settings"
        case "session_dead", "stale_request": return "Open Personal Flow to start a session"
        case "unauthorized": return "Pair this iPhone in Personal Flow"
        case "daemon_unreachable", "network_unreachable": return "Can't reach the Mac — it's saved"
        case "busy_timeout": return "The Mac didn't answer — it's saved"
        case "model_missing": return "No Mac and no offline model — it's saved"
        case "asr_failure", "audio_corrupt": return "That recording couldn't be read"
        case "app_group_unavailable": return "Shared storage unavailable"
        case "keyboard_full_access_off": return "Turn on Full Access in Settings"
        default: return code
        }
    }

    /// Called by the view once the text has actually been placed in the document.
    public func acknowledge(requestID: UUID, outcome: AckOutcome) {
        guard let container else { return }
        let now = Date()
        let envelope = Envelope(
            kind: .ack,
            requestID: requestID,
            createdAt: now,
            expiresAt: now.addingTimeInterval(300),
            owner: Owner(keyboardInstanceID: instanceID, generation: generation),
            payload: AckPayload(outcome: outcome, at: now)
        )
        try? AppGroupIO.write(envelope, to: AppGroup.ackURL(container: container, requestID: requestID))
        DarwinNotification.envelopeUpdated.post()
    }

    public func clearResult() {
        status = hostAlive ? .idle : .deadSession
    }

    // MARK: - Document identity

    /// Bumped by the view controller whenever the text input object or the selection
    /// changes. It is deliberately coarse: a spurious bump only downgrades an auto-insert
    /// to an Insert button, which is the safe direction. A missed one would put his words
    /// in the wrong place.
    public private(set) var documentRevision = 0

    public func noteDocumentChanged() {
        documentRevision += 1
    }

    // MARK: - Host state

    /// The app must have written a heartbeat recently. A stale file means the app was
    /// killed — better to say "open Personal Flow" than to wait on a corpse.
    private var hostAlive: Bool {
        guard let hostState, let heartbeat = lastHeartbeat else { return false }
        guard Date().timeIntervalSince(heartbeat) < 15 else { return false }
        return hostState != .interrupted && hostState != .expired
    }

    private var lastHeartbeat: Date?

    private func refreshHostState() {
        guard let container else { return }
        guard let envelope = try? AppGroupIO.read(
            HostStatePayload.self, from: AppGroup.hostStateURL(container: container)
        ) else {
            hostState = nil
            lastHeartbeat = nil
            return
        }
        hostState = envelope.payload.state
        lastHeartbeat = envelope.payload.heartbeatAt
    }

    private func observeHost() {
        DarwinNotification.envelopeUpdated.observe { [weak self] in
            Task { @MainActor in self?.refreshHostState() }
        }
    }

    // MARK: - Diagnostics

    // One line, not a multi-line block: the keyboard's height is fixed and shared with the
    // key rows below, so a multi-line diagnostics string was getting silently squeezed and
    // ellipsis-truncated before it ever reached the memory figure (found on real hardware
    // 2026-08-05). A single line can scroll horizontally instead of being cut off.
    public var diagnosticsText: String {
        "inst \(instanceID.uuidString.prefix(8))  gen \(generation)  "
        + "full-access \(hasFullAccess ? "on" : "OFF")  "
        + "group \(probe.availability.rawValue)  "
        + "host \(hostState?.rawValue ?? "unknown")\(hostAlive ? "" : " (dead)")  "
        + "mem \(memory.summary)  "
        + (micProbe.map { "MIC \($0.outcome.rawValue)" } ?? "MIC pending")
    }

    private func note(_ text: String) {
        log.insert(text, at: 0)
        if log.count > 40 { log.removeLast(log.count - 40) }
    }
}
