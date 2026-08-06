#if os(iOS)
import AVFoundation
import Foundation
import Observation
import PersonalFlowContracts
import UIKit

/// The container app: the only part of the iPhone product that records audio, holds a
/// credential, or talks to the Mac.
///
/// The shape is forced by two iOS facts, both proven on Anthony's phone in Phase 0B:
/// a keyboard extension cannot record and cannot launch its container app, and a suspended
/// app cannot start an audio session from the background. So a session is **started in the
/// foreground** — by opening the app — and then survives in the background, and the
/// keyboard asks it for things through durable files in the App Group. Darwin notifications
/// only wake us up; the files are the truth, so a dropped notification delays an action and
/// can never lose one.
///
/// When the session is gone, the keyboard says "Open Personal Flow" and means it. There is
/// no fake auto-restart, because a session that silently restarted would claim to have
/// heard words it never captured.
@MainActor
@Observable
public final class SessionHost {

    // MARK: - Published state

    public private(set) var state: HostState = .foregroundReady
    public private(set) var appGroup: AppGroup.Probe
    public private(set) var microphone: AVAudioApplication.recordPermission
    public private(set) var lastError: String?
    /// Newest first, capped. Carries no transcript text — logs never do.
    public private(set) var events: [Event] = []
    public private(set) var activity: Activity = .idle
    public private(set) var pendingCount = 0
    /// Of `pendingCount`, how many the Mac has refused often enough that they will not be
    /// tried again. Shown, rather than left as a silent lie about "it clears itself".
    public private(set) var stuckCount = 0
    public private(set) var lastDictation: Delivered?
    public private(set) var reachability: DictateClient.Reachability = .notPaired
    public private(set) var offlineAvailability: OfflineTranscriber.Availability?
    public private(set) var recordedSeconds: Double = 0
    public private(set) var inputLevel: Float = 0
    /// When the idle timer will end the session and the keyboard will need the app again.
    public private(set) var sessionExpiresAt: Date?

    public enum Activity: Equatable, Sendable {
        case idle
        case recording(source: DictateSource)
        case uploading
        case transcribingOnDevice
    }

    public struct Delivered: Identifiable, Sendable, Equatable {
        public let id: UUID
        public let text: String
        public let isPolished: Bool
        public let source: DictateSource
        public let at: Date
        /// True when this came from the on-device fallback and the Mac has yet to see it.
        public let offline: Bool
    }

    public struct Event: Identifiable, Sendable {
        public let id = UUID()
        public let at: Date
        public let text: String
    }

    // MARK: - Collaborators

    public let credentials: DeviceCredentials
    private let recorder = DictationRecorder()
    private let spool: DictationSpool
    /// The keyboard's spool, in the shared App Group container. `nil` when the container is
    /// unreachable — then the keyboard could not have written anything either.
    private let keyboardSpool: DictationSpool?
    private let offline = OfflineTranscriber()
    private var client: DictateClient

    // MARK: - Session identity

    public let hostSessionID = UUID()
    private var generation = 0
    private var lastSequence = 0
    private var activeRequestID: UUID?
    private var activeSource: DictateSource = .iPhoneApp
    private var activeOwner = Owner(keyboardInstanceID: UUID(), generation: 0)
    private var heartbeat: Timer?
    private var uploadTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    /// The recording `deliver()` is sending right now, so the retry sweep skips it.
    private var deliveringRequestID: UUID?

    /// A live microphone session costs battery and keeps the orange recording indicator
    /// lit, so an armed session that goes unused expires rather than running until the
    /// phone dies. Expiry is honest: the keyboard immediately says the session is gone.
    public static let idleTimeout: TimeInterval = 30 * 60

    /// The daemon's own `max_audio_seconds` default. Recording past it produces a file the
    /// Mac will refuse, so the phone stops at the same line and sends what it has.
    public static let maximumRecordingSeconds: Double = 240

    public init(
        credentials: DeviceCredentials = DeviceCredentials(),
        spool: DictationSpool = DictationSpool(directory: DictationSpool.defaultDirectory())
    ) {
        // Phase 3B. Anthony paired this iPhone when the token was app-private and invisible
        // to the keyboard. Moving it into the shared access group has to happen before
        // anything reads it, or the first launch after the update looks like a fresh
        // install and he goes back to the Mac for a code he should never need again.
        DeviceCredentials.migrateFromAppPrivateStorage()

        self.credentials = credentials
        self.spool = spool
        self.client = DictateClient(credentials: credentials)
        let probe = AppGroup.probe()
        self.appGroup = probe
        // The keyboard now records and uploads for itself, and a recording it could not
        // deliver is left here. Retries are still the app's job — that is the half of the
        // old "the keyboard never owns network retries" guardrail that survived 3B — so
        // the app has to be able to see that directory at all.
        self.keyboardSpool = probe.isUsable
            ? AppGroup.containerURL().map { DictationSpool(directory: AppGroup.keyboardSpoolURL(container: $0)) }
            : nil
        self.microphone = DictationRecorder.microphoneStatus()

        spool.sweep()
        keyboardSpool?.sweep()
        pendingCount = allPending().count
        observeSystemNotifications()
        startHeartbeat()
        log("host \(hostSessionID.uuidString.prefix(8)) ready; app group \(appGroup.availability.rawValue)")
        publishHostState()
        writeDiagnosticsFile()

        Task { await refreshReachability() }
    }

    // MARK: - Permissions and pairing

    public func requestMicrophone() async {
        _ = await DictationRecorder.requestMicrophone()
        microphone = DictationRecorder.microphoneStatus()
        log("microphone: \(microphone == .granted ? "granted" : "not granted")")
    }

    public func pair(code: String) async -> Result<PairedDevice, DictateError> {
        let name = UIDevice.current.name
        do {
            let claim = try await client.pair(code: code, deviceName: name)
            try credentials.save(claim: claim)
            client = DictateClient(credentials: credentials)
            log("paired with the Mac as device \(claim.deviceID)")
            await refreshReachability()
            retryPending()
            return .success(PairedDevice(deviceID: claim.deviceID, deviceName: claim.deviceName, pairedAt: Date()))
        } catch let error as DictateError {
            log("pairing refused: \(error.code)")
            return .failure(error)
        } catch {
            return .failure(.unreachable(error.localizedDescription))
        }
    }

    public func unpair() {
        try? credentials.forget()
        client = DictateClient(credentials: credentials)
        reachability = .notPaired
        log("unpaired — the token was deleted from the Keychain")
    }

    public func setEndpoint(_ endpoint: DaemonEndpoint) {
        credentials.endpoint = endpoint
        client = DictateClient(credentials: credentials)
        Task { await refreshReachability() }
    }

    public func refreshReachability() async {
        reachability = await client.reachability()
        if reachability == .reachable { retryPending() }
    }

    public func refreshOfflineAvailability() async {
        offlineAvailability = await offline.availability()
    }

    public func downloadOfflineModel(progress: @Sendable @escaping (Double) -> Void) async -> String? {
        do {
            try await offline.installAssets(progress: progress)
            await refreshOfflineAvailability()
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: - Session

    public var isSessionLive: Bool { recorder.isEngineRunning }

    /// Arms the session. Must run in the foreground — that is the iOS constraint the whole
    /// architecture is built around, so it is checked rather than assumed.
    public func startSession() {
        guard UIApplication.shared.applicationState == .active else {
            log("refused to arm a session from the background — iOS does not allow it")
            return
        }
        guard !recorder.isEngineRunning else {
            touchSession()
            return
        }
        do {
            try recorder.startEngine()
            generation += 1
            state = .foregroundReady
            lastError = nil
            touchSession()
            log("session armed (generation \(generation)) — the keyboard can dictate now")
        } catch let error as DictationRecorder.RecorderError {
            lastError = error.errorDescription
            log("could not arm the session: \(error.code)")
        } catch {
            lastError = error.localizedDescription
        }
        publishHostState()
    }

    public func endSession(reason: String) {
        uploadTask?.cancel()
        recorder.cancelRecording()
        recorder.stopEngine()
        activity = .idle
        sessionExpiresAt = nil
        state = .expired
        log("session ended (\(reason))")
        publishHostState()
    }

    private func touchSession() {
        sessionExpiresAt = Date().addingTimeInterval(Self.idleTimeout)
    }

    // MARK: - Dictation, from either surface

    /// Dictation started from the app's own screen. Same pipeline as the keyboard's — one
    /// path, so there is only one set of behaviour to get right.
    public func startDictationFromApp() {
        if !recorder.isEngineRunning { startSession() }
        beginRecording(requestID: UUID(), source: .iPhoneApp, owner: nil)
    }

    public func stopDictationFromApp() {
        finishRecording(owner: nil)
    }

    public func cancelDictation() {
        guard let requestID = activeRequestID else { return }
        recorder.cancelRecording()
        activity = .idle
        activeRequestID = nil
        writeResult(requestID: requestID, owner: activeOwner, state: "cancelled", errorCode: "cancelled")
        state = currentReadyState
        publishHostState()
    }

    private func beginRecording(requestID: UUID, source: DictateSource, owner: Owner?) {
        guard activeRequestID == nil else {
            // A second keyboard instance (a different app) asked to start while the first
            // one's dictation is still open. Refusing silently used to leave that keyboard
            // with nothing to read, so after 1.5 s it said "Open Personal Flow" — which is
            // a lie: the app is running and busy. Say the true thing, and end the orphaned
            // recording, because the keyboard that started it no longer exists to stop it.
            log("a start arrived while \(activeRequestID?.uuidString.prefix(8) ?? "?") was still recording")
            if let owner {
                writeResult(requestID: requestID, owner: owner, state: "failed", errorCode: "busy_timeout")
            }
            finishRecording(owner: nil)
            return
        }
        guard microphone == .granted else {
            lastError = "Personal Flow needs the microphone."
            if let owner {
                writeResult(requestID: requestID, owner: owner, state: "failed", errorCode: "microphone_denied")
            }
            return
        }
        guard recorder.isEngineRunning else {
            // The honest answer, and the one the whole design is built to give: a session
            // has to be armed from the foreground, so the keyboard is told to open the app.
            if let owner {
                writeResult(requestID: requestID, owner: owner, state: "session_dead", errorCode: "session_dead")
            }
            state = .expired
            publishHostState()
            return
        }

        do {
            try recorder.beginRecording(to: spool.audioURL(for: requestID))
            activeRequestID = requestID
            activeSource = source
            if let owner { activeOwner = owner }
            activity = .recording(source: source)
            state = .recording
            recordedSeconds = 0
            touchSession()
            log("recording \(requestID.uuidString.prefix(8)) from \(source.rawValue)")
            if let owner {
                writeResult(requestID: requestID, owner: owner, state: "recording", errorCode: nil)
            }
        } catch {
            lastError = error.localizedDescription
            if let owner {
                writeResult(requestID: requestID, owner: owner, state: "failed", errorCode: "asr_failure")
            }
        }
        publishHostState()
    }

    private func finishRecording(owner: Owner?) {
        guard let requestID = activeRequestID else { return }
        let source = activeSource
        let resultOwner = owner ?? activeOwner
        activeRequestID = nil
        state = currentReadyState

        guard let finished = recorder.finishRecording() else {
            writeResult(requestID: requestID, owner: resultOwner, state: "failed", errorCode: "asr_failure")
            activity = .idle
            publishHostState()
            return
        }

        // Under a fifth of a second is a mis-tap, not a dictation. Uploading it would cost
        // a round trip to be told there is no speech in it.
        guard finished.seconds >= 0.2 else {
            try? FileManager.default.removeItem(at: finished.url)
            writeResult(requestID: requestID, owner: resultOwner, state: "cancelled", errorCode: "cancelled")
            activity = .idle
            log("recording was too short to be speech — discarded")
            publishHostState()
            return
        }

        let request = DictateRequest(
            requestID: requestID,
            source: source,
            audioFilename: spool.audioURL(for: requestID).lastPathComponent,
            createdAt: Date(),
            polishDeadlineMS: 0
        )
        do {
            // On disk BEFORE the POST — the contract's promise that no dictation is lost.
            try spool.enqueue(request)
            pendingCount = allPending().count
        } catch {
            writeResult(requestID: requestID, owner: resultOwner, state: "failed", errorCode: "asr_failure")
            activity = .idle
            log("could not save the recording: \(error.localizedDescription)")
            publishHostState()
            return
        }

        activity = .uploading
        writeResult(requestID: requestID, owner: resultOwner, state: "uploading", errorCode: nil)
        publishHostState()

        uploadTask = Task { [weak self] in
            await self?.deliver(requestID: requestID, owner: resultOwner, seconds: finished.seconds)
        }
    }

    // MARK: - Delivery

    private func deliver(requestID: UUID, owner: Owner, seconds: Double) async {
        guard let entry = spool.entry(for: requestID) else { return }
        let audioURL = spool.audioURL(for: requestID)
        deliveringRequestID = requestID
        defer { deliveringRequestID = nil }

        do {
            let audio = try Data(contentsOf: audioURL)
            let response = try await client.dictate(entry, audio: audio, audioSeconds: seconds)
            spool.complete(requestID)
            pendingCount = allPending().count
            activity = .idle
            lastDictation = Delivered(
                id: requestID, text: response.text, isPolished: response.polished,
                source: entry.request.source, at: Date(), offline: false
            )
            touchSession()
            writeResult(requestID: requestID, owner: owner, state: "done",
                        text: response.text, isPolished: response.polished, errorCode: nil)
            log("delivered \(requestID.uuidString.prefix(8)) in \(response.timings.total) ms"
                + (response.polished ? "" : " (unpolished: \(response.polishSkippedReason ?? "?"))"))
        } catch let error as DictateError {
            spool.recordAttempt(requestID, errorCode: error.code)
            await fallBackOffline(requestID: requestID, owner: owner, after: error)
        } catch {
            spool.recordAttempt(requestID, errorCode: "daemon_unreachable")
            await fallBackOffline(requestID: requestID, owner: owner,
                                  after: .unreachable(error.localizedDescription))
        }
        publishHostState()
    }

    /// The Mac could not answer. If it is a *reachability* problem, transcribe on the device
    /// so he still gets his words, mark it unpolished, and keep the recording so the Mac can
    /// do it properly later. If the Mac answered and refused, that is not a network problem
    /// and inventing a local transcription would only hide it.
    private func fallBackOffline(requestID: UUID, owner: Owner, after error: DictateError) async {
        let worthFallingBackOn = ["daemon_unreachable", "busy_timeout"].contains(error.code)
        guard worthFallingBackOn else {
            activity = .idle
            lastError = error.message
            writeResult(requestID: requestID, owner: owner, state: "failed", errorCode: error.code)
            log("failed \(requestID.uuidString.prefix(8)): \(error.code)")
            return
        }

        activity = .transcribingOnDevice
        log("Mac unreachable (\(error.code)) — transcribing on the iPhone instead")
        do {
            let text = try await offline.transcribe(fileURL: spool.audioURL(for: requestID))
            activity = .idle
            lastDictation = Delivered(
                id: requestID, text: text, isPolished: false,
                source: activeSource, at: Date(), offline: true
            )
            // is_polished false is not decoration: it is what tells the keyboard, and him,
            // that this text has had no vocabulary pass, no snippets and no cleanup.
            writeResult(requestID: requestID, owner: owner, state: "done",
                        text: text, isPolished: false, errorCode: nil)
            log("transcribed on the iPhone; kept for the Mac to redo properly")
        } catch {
            activity = .idle
            lastError = error.localizedDescription
            let code = (error as? OfflineTranscriber.OfflineError)?.code ?? "asr_failure"
            writeResult(requestID: requestID, owner: owner, state: "failed", errorCode: code)
            log("on-device transcription failed too: \(code) — the recording is kept")
        }
    }

    /// Re-sends everything still in the spool. Called when pairing succeeds, when the Mac
    /// becomes reachable, and when the app comes back to the foreground.
    /// After this many failed sends, a recording is treated as undeliverable rather than
    /// retried forever. It is not deleted — `stuckCount` reports it and it stays on disk
    /// until the 14-day sweep — but it stops blocking everything queued behind it.
    public static let maximumAttempts = 6

    /// Everything waiting, from BOTH spools, oldest first — the app's own recordings and
    /// the keyboard's undelivered ones, interleaved by when they were spoken so they come
    /// back in the order he said them rather than grouped by which surface captured them.
    private func allPending() -> [(spool: DictationSpool, entry: SpooledDictation)] {
        var all = spool.pending().map { (spool: spool, entry: $0) }
        if let keyboardSpool {
            all += keyboardSpool.pending().map { (spool: keyboardSpool, entry: $0) }
        }
        return all.sorted { $0.entry.request.createdAt < $1.entry.request.createdAt }
    }

    public func retryPending() {
        let waiting = allPending()
        guard !waiting.isEmpty else {
            pendingCount = 0
            stuckCount = 0
            return
        }
        // Triggered from init, pairing, every foreground, every reachability check and a
        // button. Without this guard two overlapping runs upload the same recordings twice
        // and race each other's `spool.complete`. Found by the Phase 3 review.
        guard retryTask == nil else { return }

        retryTask = Task { [weak self] in
            defer { Task { @MainActor in self?.retryTask = nil } }
            guard let self else { return }
            // One reachability check for the whole run, not one per entry.
            guard await self.client.reachability().canUpload else { return }

            for (spool, entry) in waiting {
                let requestID = entry.request.requestID
                // Never race the live upload: `finishRecording` spools BEFORE it starts
                // delivering, so a foreground transition at that moment used to pick up
                // the very recording already in flight.
                if requestID == self.deliveringRequestID { continue }
                if entry.attempts >= Self.maximumAttempts { continue }
                // Claimed by the keyboard's own upload, in another process. `deliveringRequestID`
                // only ever covered this app's in-flight send; the keyboard's needs a claim
                // on disk, because there is no shared memory to check. (Phase 3B review.)
                if entry.isClaimed() { continue }

                let url = spool.audioURL(for: requestID)
                guard let audio = try? Data(contentsOf: url) else {
                    spool.complete(requestID)                     // orphan; nothing to send
                    continue
                }
                do {
                    let seconds = Double(audio.count) / (DictationAudioFormat.sampleRate * 2)
                    let response = try await self.client.dictate(entry, audio: audio, audioSeconds: seconds)
                    spool.complete(requestID)
                    self.log("re-sent \(requestID.uuidString.prefix(8)) — the Mac has it now")
                    // Only replace what is on screen if this is the very dictation he is
                    // looking at; otherwise a background catch-up would overwrite newer text.
                    if self.lastDictation?.id == requestID {
                        self.lastDictation = Delivered(
                            id: requestID, text: response.text,
                            isPolished: response.polished, source: entry.request.source,
                            at: Date(), offline: false
                        )
                    }
                } catch let error as DictateError {
                    spool.recordAttempt(requestID, errorCode: error.code)
                    if error.code == "daemon_unreachable" || error.code == "busy_timeout" {
                        break        // the Mac went away again; everything else waits too
                    }
                    // The Mac answered and refused THIS recording — too long, corrupt, a
                    // conflicting request id. Retrying it can never work, and returning
                    // here used to abandon every newer recording behind it, permanently.
                    self.log("the Mac refused \(requestID.uuidString.prefix(8)): \(error.code) — moving on")
                    continue
                } catch {
                    spool.recordAttempt(requestID, errorCode: "daemon_unreachable")
                    break
                }
            }
            let remaining = self.allPending()
            self.pendingCount = remaining.count
            self.stuckCount = remaining.filter { $0.entry.attempts >= Self.maximumAttempts }.count
        }
    }

    // MARK: - Command files (the durable channel)

    public func drainCommands() {
        guard let container = AppGroup.containerURL() else { return }
        let urls = (try? AppGroupIO.pendingCommandURLs(container: container)) ?? []
        for url in urls {
            guard let envelope = try? AppGroupIO.read(CommandPayload.self, from: url) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            defer { try? FileManager.default.removeItem(at: url) }

            // A replayed or out-of-order file is ignored, never acted on twice.
            guard envelope.payload.sequence > lastSequence else { continue }
            lastSequence = envelope.payload.sequence

            guard !envelope.isExpired() else {
                writeResult(requestID: envelope.requestID, owner: envelope.owner,
                            state: "expired", errorCode: "stale_request")
                continue
            }
            apply(envelope)
        }
        drainAcks(container: container)
    }

    private func apply(_ envelope: Envelope<CommandPayload>) {
        guard let requestID = envelope.requestID else { return }
        touchSession()
        switch envelope.payload.action {
        case .start:
            guard state != .interrupted, state != .expired else {
                writeResult(requestID: requestID, owner: envelope.owner,
                            state: "session_dead", errorCode: "session_dead")
                return
            }
            beginRecording(requestID: requestID, source: .iPhoneKeyboard, owner: envelope.owner)
        case .stop:
            finishRecording(owner: envelope.owner)
        case .cancel:
            recorder.cancelRecording()
            activeRequestID = nil
            activity = .idle
            state = currentReadyState
            writeResult(requestID: requestID, owner: envelope.owner, state: "cancelled", errorCode: "cancelled")
            publishHostState()
        }
    }

    /// The keyboard writes an ack once text has actually landed in the document. Nothing
    /// depends on it, but an un-drained directory grows forever, and the log line is the
    /// only record that insertion really happened.
    private func drainAcks(container: URL) {
        let directory = AppGroup.directoryURL(container: container, .acks)
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in urls where url.pathExtension == "json" {
            if let envelope = try? AppGroupIO.read(AckPayload.self, from: url) {
                log("keyboard \(envelope.payload.outcome.rawValue) the text")
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - Writing to the App Group

    private func writeResult(
        requestID: UUID?, owner: Owner, state resultState: String,
        text: String? = nil, isPolished: Bool = false, errorCode: String?
    ) {
        guard let requestID, let container = AppGroup.containerURL() else { return }
        let now = Date()
        let envelope = Envelope(
            kind: .result,
            requestID: requestID,
            createdAt: now,
            // Long enough that a slow polish still lands inside it, short enough that text
            // cannot be auto-inserted into whatever he happens to be doing an hour later.
            expiresAt: now.addingTimeInterval(300),
            owner: owner,                 // echoed verbatim so the keyboard can prove ownership
            payload: ResultPayload(
                state: resultState, text: text, isPolished: isPolished,
                source: activeSource.rawValue, errorCode: errorCode
            )
        )
        try? AppGroupIO.write(envelope, to: AppGroup.resultURL(container: container, requestID: requestID))
        DarwinNotification.envelopeUpdated.post()
    }

    private func publishHostState() {
        guard let container = AppGroup.containerURL() else { return }
        let now = Date()
        let envelope = Envelope(
            kind: .hostState,
            requestID: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(30),
            owner: activeOwner,
            payload: HostStatePayload(
                hostSessionID: hostSessionID,
                generation: generation,
                state: state,
                heartbeatAt: now,
                canCapture: recorder.isEngineRunning && microphone == .granted
            )
        )
        try? AppGroupIO.write(envelope, to: AppGroup.hostStateURL(container: container))
        DarwinNotification.envelopeUpdated.post()
    }

    private var currentReadyState: HostState {
        UIApplication.shared.applicationState == .active ? .foregroundReady : .backgroundReady
    }

    // MARK: - Heartbeat and lifecycle

    private func startHeartbeat() {
        let timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        heartbeat = timer
    }

    private func tick() {
        recordedSeconds = recorder.recordedSeconds
        inputLevel = recorder.inputLevel
        drainCommands()                     // the poll that makes the notification optional
        sweepStaleResults()

        // A recording that never receives a stop would otherwise hold the microphone open
        // for as long as the phone has battery — and because the idle timer skips while a
        // recording is active, nothing would ever end it. That is reachable: a second
        // keyboard instance can orphan the first one's dictation. So the recording itself
        // is capped, and capping it DELIVERS what was captured rather than dropping it.
        if activeRequestID != nil, recordedSeconds >= Self.maximumRecordingSeconds {
            log("recording hit the \(Int(Self.maximumRecordingSeconds))s cap — sending what was captured")
            finishRecording(owner: nil)
            return
        }

        if let expiry = sessionExpiresAt, Date() >= expiry, recorder.isEngineRunning, activeRequestID == nil {
            endSession(reason: "idle for \(Int(Self.idleTimeout / 60)) minutes")
            return
        }
        publishHostState()
        diagnosticsTicks += 1
        if diagnosticsTicks % 8 == 0 { writeDiagnosticsFile() }   // ~every 12 s
    }

    private var diagnosticsTicks = 0

    /// Result files are read and deleted by the keyboard that was waiting for them. Every
    /// other one — an app-initiated dictation, a keyboard that gave up, an expired command
    /// — has no reader, and used to stay in the shared container forever holding transcript
    /// text. Found by the Phase 3 review: a privacy problem before it is a disk one.
    private func sweepStaleResults() {
        guard let container = AppGroup.containerURL() else { return }
        let directory = AppGroup.directoryURL(container: container, .results)
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in urls where url.pathExtension == "json" {
            guard let envelope = try? AppGroupIO.read(ResultPayload.self, from: url) else {
                try? FileManager.default.removeItem(at: url)   // unreadable: no reader can use it either
                continue
            }
            if envelope.isExpired() { try? FileManager.default.removeItem(at: url) }
        }
    }

    private func observeSystemNotifications() {
        let center = NotificationCenter.default

        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            // Read the value out here: a Notification is not Sendable, so carrying it
            // across the actor boundary is a Swift 6 data race.
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            MainActor.assumeIsolated {
                guard let self, AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
                // A call or Siri took the microphone. Whatever was being recorded is
                // incomplete, and there is no auto-resume: silently continuing would
                // produce a transcript with a hole in it that reads as though he never
                // said the missing words.
                if let requestID = self.activeRequestID {
                    self.recorder.cancelRecording()
                    self.activeRequestID = nil
                    self.writeResult(requestID: requestID, owner: self.activeOwner,
                                     state: "session_dead", errorCode: "session_dead")
                }
                self.recorder.stopEngine(deactivateSession: false)
                self.activity = .idle
                self.state = .interrupted
                self.log("interrupted (call or Siri) — session dead until you reopen the app")
                self.publishHostState()
            }
        }

        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            MainActor.assumeIsolated {
                guard let self, self.recorder.isEngineRunning else { return }
                // Only reasons that actually change the input device matter. Acting on all
                // of them was a real bug (found by the Phase 3 review): `.categoryChange`
                // is posted by our OWN `setCategory` + `setActive` when a session is armed,
                // and by any other app taking a category — so a notification sound or an
                // AirPods ear-detection blip used to tear down a live dictation.
                let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
                let inputActuallyChanged: Bool
                switch reason {
                case .newDeviceAvailable, .oldDeviceUnavailable, .override,
                     .routeConfigurationChange, .noSuitableRouteForCategory:
                    inputActuallyChanged = true
                default:
                    inputActuallyChanged = false     // .categoryChange, .wakeFromSleep, .unknown
                }
                guard inputActuallyChanged else { return }

                if self.activeRequestID != nil {
                    // Mid-dictation, and the microphone really did change. The audio on disk
                    // is at the old sample rate, so continuing would splice two rates into
                    // one file. End it — but END it, do not throw it away: what he already
                    // said is on disk and gets sent. Deleting it would break the contract's
                    // "no dictation is ever lost" on a merely inconvenient event.
                    self.log("audio route changed mid-dictation (reason \(raw)) — sending what was captured")
                    self.finishRecording(owner: nil)
                }
                let recovered = self.recorder.handleRouteChange()
                if !recovered && !self.recorder.isEngineRunning {
                    self.state = .expired
                    self.log("audio route changed (reason \(raw)) and the session could not be rebuilt")
                }
                self.publishHostState()
            }
        }

        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.recorder.stopEngine(deactivateSession: false)
                self.state = .expired
                self.log("media services were reset — session expired")
                self.publishHostState()
            }
        }

        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.state == .foregroundReady { self.state = .backgroundReady }
                self.publishHostState()
            }
        }

        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.state == .backgroundReady { self.state = .foregroundReady }
                self.microphone = DictationRecorder.microphoneStatus()
                self.publishHostState()
                Task { await self.refreshReachability() }
            }
        }

        for name in [DarwinNotification.recordStart, .recordStop, .recordCancel] {
            name.observe { [weak self] in
                Task { @MainActor in self?.drainCommands() }
            }
        }
    }

    /// Writes the state of the world into the app's OWN container, where it can be pulled
    /// off the device with `devicectl … --domain-type appDataContainer` and read directly.
    ///
    /// This exists because of a wasted hour on 2026-08-06: the App Group container looked
    /// empty from the Mac and there was no way to tell "the entitlement is not working" from
    /// "the tool is showing me a different view" without asking Anthony to read a screen to
    /// me. A file the app writes about itself settles it, and it costs nothing.
    public func writeDiagnosticsFile() {
        let payload: [String: Any] = [
            "written_at": ISO8601DateFormatter().string(from: Date()),
            "build": "phase3",
            "app_group": [
                "availability": appGroup.availability.rawValue,
                "container_path": appGroup.containerPath ?? "",
                "detail": appGroup.detail ?? "",
                "usable": appGroup.isUsable
            ],
            "paired": credentials.isPaired,
            "endpoint": credentials.endpoint.displayText,
            "microphone": microphone == .granted ? "granted"
                : (microphone == .denied ? "denied" : "undetermined"),
            "session_live": recorder.isEngineRunning,
            "state": state.rawValue,
            "pending_uploads": pendingCount,
            "reachability": String(describing: reachability),
            // Written by the KEYBOARD, read here: see MicrophoneProbe for why it has to
            // travel this way rather than being read off the device directly.
            "keyboard_microphone": MicrophoneProbe.lastResult().map {
                ["outcome": $0.outcome.rawValue, "permission": $0.permission,
                 "frames": Int($0.framesSeen), "sample_rate": $0.sampleRate,
                 "detail": $0.detail, "summary": $0.summary]
            } ?? ["outcome": "not_run_yet"],
            "recent_log": events.prefix(30).map { $0.text }
        ]
        let url = spool.audioDirectory
            .deletingLastPathComponent()          // …/PersonalFlow
            .appendingPathComponent("diagnostics.json", isDirectory: false)
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
        else { return }
        try? data.write(to: url, options: [.atomic])
    }

    // MARK: - Log

    public func log(_ text: String) {
        events.insert(Event(at: Date(), text: text), at: 0)
        if events.count > 120 { events.removeLast(events.count - 120) }
    }

    public func exportText() -> String {
        let formatter = ISO8601DateFormatter()
        let header = """
        Personal Flow — iPhone diagnostics
        host_session_id: \(hostSessionID)
        state: \(state.rawValue)   generation: \(generation)
        app_group: \(appGroup.availability.rawValue) \(appGroup.containerPath ?? "-")
        paired: \(credentials.isPaired)   endpoint: \(credentials.endpoint.displayText)
        reachability: \(reachability)   pending uploads: \(pendingCount)
        microphone: \(microphone == .granted ? "granted" : "not granted")
        memory: \(MemoryProbe.current().summary)

        """
        return header + events.reversed().map { "\(formatter.string(from: $0.at))  \($0.text)" }.joined(separator: "\n")
    }
}
#endif
