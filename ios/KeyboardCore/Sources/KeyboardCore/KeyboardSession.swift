import Foundation
import PersonalFlowContracts
import Observation

/// The keyboard's half of the App Group protocol.
///
/// It writes command files, waits for the app's result, and decides what may be inserted.
/// It never loads ML, never talks to the network, and never retries uploads — those belong
/// to the container app (plan, Phase 3: "Keyboard extension never loads ML, never owns
/// network retries").
@MainActor
@Observable
public final class KeyboardSession {

    public enum Status: Equatable, Sendable {
        case idle
        case noFullAccess
        case appGroupUnavailable(String)
        case waitingForHost          // command written, waiting for the app to answer
        case recording
        case deadSession             // honest: "Open Personal Flow to start a session"
        case resultReady(String, autoInserted: Bool)
        case failed(String)

        public var isBlocking: Bool {
            switch self {
            case .noFullAccess, .appGroupUnavailable, .deadSession, .failed: return true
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

    private var sequence = 0
    private var awaitingRequestID: UUID?
    private var pollTimer: Timer?
    private let hasFullAccess: Bool
    private let container: URL?
    private let probe: AppGroup.Probe

    /// Ack timeout from docs/CONTRACTS.md: after posting `rec.start`, wait 1.5 s for a
    /// result showing `recording`; no ack → honest dead-session UI.
    public static let ackTimeout: TimeInterval = 1.5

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
        }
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
        status = .waitingForHost

        guard write(action: .start, requestID: requestID, container: container) else { return }
        DarwinNotification.recordStart.post()

        // The notification is only a hint. If no result appears within the ack timeout we
        // tell the truth rather than spinning forever.
        let deadline = Date().addingTimeInterval(Self.ackTimeout)
        schedulePolling(until: deadline, requestID: requestID)
    }

    public func stopDictation() {
        guard let container, let requestID = awaitingRequestID else { return }
        sequence += 1
        guard write(action: .stop, requestID: requestID, container: container) else { return }
        DarwinNotification.recordStop.post()
        status = .waitingForHost
        schedulePolling(until: Date().addingTimeInterval(10), requestID: requestID)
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

    private func schedulePolling(until deadline: Date, requestID: UUID) {
        pollTimer?.invalidate()
        // The Timer instance is never captured by the inner Task — under Swift 6 strict
        // concurrency, sending a Timer across the actor boundary is a data race.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.memory = .current()
                self.refreshHostState()
                if self.consumeResult(requestID: requestID) {
                    self.pollTimer?.invalidate()
                } else if Date() >= deadline {
                    self.pollTimer?.invalidate()
                    if self.status == .waitingForHost {
                        self.status = .deadSession
                        self.note("no answer within \(Self.ackTimeout)s — dead session")
                    }
                }
            }
        }
        RunLoop.main.add(pollTimer!, forMode: .common)
    }

    /// Returns true when a terminal result was consumed.
    @discardableResult
    private func consumeResult(requestID: UUID) -> Bool {
        guard let container else { return false }
        let url = AppGroup.resultURL(container: container, requestID: requestID)
        guard let envelope = try? AppGroupIO.read(ResultPayload.self, from: url) else { return false }

        if envelope.payload.state == "recording" {
            status = .recording
            return false            // not terminal — keep waiting for the stop result
        }

        let decision = InsertPolicy.decide(
            result: envelope,
            identity: KeyboardIdentity(
                instanceID: instanceID, generation: generation, awaitingRequestID: awaitingRequestID
            )
        )
        switch decision {
        case .autoInsert(let text):
            status = .resultReady(text, autoInserted: true)
            note("auto-insert allowed (identity fully matched)")
        case .offerButton(let text, let reason):
            status = .resultReady(text, autoInserted: false)
            note("Insert BUTTON required: \(reason.rawValue)")
        case .none(let reason):
            status = reason == .failed
                ? .failed(envelope.payload.errorCode ?? envelope.payload.state)
                : .idle
            note("no insert: \(reason.rawValue)")
        }
        try? FileManager.default.removeItem(at: url)
        awaitingRequestID = nil
        return true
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
        + "mem \(memory.summary)"
    }

    private func note(_ text: String) {
        log.insert(text, at: 0)
        if log.count > 40 { log.removeLast(log.count - 40) }
    }
}
