#if os(iOS)
import AVFoundation
import Foundation
import PersonalFlowContracts
import UIKit

/// Phase 0B gate: "foreground-started background capture + command-file round-trip +
/// interruption honesty".
///
/// The three things this has to prove, and how:
/// 1. **Background capture** — the session is started in the foreground (a suspended app
///    cannot start one), then keeps running once the app is backgrounded. Proof is
///    `secondsCapturedWhileBackgrounded` climbing while the app is not on screen.
/// 2. **Command round-trip** — commands arrive as durable FILES. Darwin notifications only
///    wake us; a 2-second poll drains the same directory, so a dropped notification
///    delays an action but can never lose one.
/// 3. **Interruption honesty** — a phone call marks the session `interrupted` and it stays
///    that way. Nothing auto-resumes; the keyboard is told to say "open Personal Flow".
@MainActor
public final class SessionHost: ObservableObject {

    public struct CaptureStats: Sendable, Equatable {
        public var framesCaptured: UInt64 = 0
        public var secondsCaptured: Double = 0
        public var secondsCapturedWhileBackgrounded: Double = 0
        public var lastBufferAt: Date?
        public var sampleRate: Double = 0
    }

    public struct Event: Identifiable, Sendable {
        public let id = UUID()
        public let at: Date
        public let text: String
    }

    @Published public private(set) var state: HostState = .foregroundReady
    @Published public private(set) var capture = CaptureStats()
    @Published public private(set) var events: [Event] = []
    @Published public private(set) var appGroup: AppGroup.Probe
    @Published public private(set) var memory: MemoryProbe = .current()
    @Published public private(set) var commandsProcessed = 0
    @Published public private(set) var microphoneAuthorized = false

    public let hostSessionID = UUID()
    private var generation = 0
    private var lastSequence = 0
    private let engine = AVAudioEngine()
    private var heartbeat: Timer?
    private let counters = CaptureCounters()
    private var activeRequestID: UUID?
    /// The keyboard instance we last heard from — echoed back so it can verify ownership.
    private var lastKnownOwner = Owner(keyboardInstanceID: UUID(), generation: 0)

    public init() {
        appGroup = AppGroup.probe()
        observeSystemNotifications()
        startHeartbeat()
        log("host session \(hostSessionID.uuidString.prefix(8)) ready; app group: \(appGroup.availability.rawValue)")
        publishHostState()
    }

    // MARK: - Capture

    public func requestMicrophoneAccess() async {
        microphoneAuthorized = await AVAudioApplication.requestRecordPermission()
        log("microphone permission: \(microphoneAuthorized ? "granted" : "DENIED")")
    }

    /// MUST be called while the app is in the foreground. iOS will not let a suspended or
    /// background-launched app begin an audio session — that limitation is the entire
    /// reason the iPhone architecture opens the app to start a session.
    public func startCapture() {
        guard state != .recording else { return }
        guard UIApplication.shared.applicationState == .active else {
            log("REFUSED to start capture from a non-active app state — this is the real iOS constraint, not a bug")
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.allowBluetoothHFP, .defaultToSpeaker])
            try session.setActive(true)
        } catch {
            state = .foregroundReady
            log("capture FAILED to activate audio session: \(error.localizedDescription)")
            publishHostState()
            return
        }
        beginTapInstallation(attempt: 1)
    }

    /// On real hardware (never in the simulator) `inputNode.inputFormat(forBus:)` can
    /// briefly report 0 channels / 0 Hz right after the audio session activates, before
    /// the route has finished settling. Calling `installTap` with that format throws an
    /// Objective-C exception — NOT a Swift `Error` — which `do`/`catch` cannot stop and
    /// which crashes the whole app instantly with no log line. So the format is validated
    /// BEFORE `installTap` is ever called, and a momentarily-invalid format is retried
    /// briefly rather than risking the crash. (First hit on real hardware 2026-08-05.)
    private func beginTapInstallation(attempt: Int) {
        let input = engine.inputNode
        let format = input.inputFormat(forBus: 0)

        guard format.sampleRate > 0, format.channelCount > 0 else {
            guard attempt <= 5 else {
                state = .foregroundReady
                log("capture FAILED: input format never became valid after \(attempt) attempts "
                    + "(\(format.sampleRate) Hz / \(format.channelCount) ch)")
                publishHostState()
                return
            }
            log("input format not ready yet (\(format.sampleRate) Hz / \(format.channelCount) ch) — retry \(attempt)/5")
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 100_000_000)
                self?.beginTapInstallation(attempt: attempt + 1)
            }
            return
        }

        counters.reset(sampleRate: format.sampleRate)
        input.removeTap(onBus: 0)
        // `@Sendable` here is load-bearing, not decoration: this closure is written inside
        // a method of the @MainActor class SessionHost, so without it Swift silently infers
        // MainActor isolation for the closure and inserts a runtime check that the current
        // queue is the main queue. installTap's block actually runs on Core Audio's
        // realtime IO thread — the check fails and traps (EXC_BREAKPOINT / SIGTRAP),
        // killing the app instantly with no catchable error and no log line. Confirmed via
        // a symbolicated device crash log 2026-08-05: the crash stack was
        // dispatch_assert_queue_fail → swift_task_checkIsolatedSwift →
        // closure #2 in SessionHost.beginTapInstallation(attempt:). `@Sendable` forces the
        // closure out of that inference so it runs, correctly, off the main actor.
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable [counters] buffer, _ in
            // Realtime audio thread: no allocation, no main-actor hops, no logging.
            counters.add(frames: UInt64(buffer.frameLength))
        }
        engine.prepare()
        do {
            try engine.start()
            generation += 1
            state = .recording
            log("capture started (generation \(generation), \(Int(format.sampleRate)) Hz)")
        } catch {
            input.removeTap(onBus: 0)
            state = .foregroundReady
            log("capture FAILED to start engine: \(error.localizedDescription)")
        }
        publishHostState()
    }

    public func stopCapture(reason: String) {
        guard engine.isRunning || state == .recording else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        state = UIApplication.shared.applicationState == .active ? .foregroundReady : .backgroundReady
        log("capture stopped (\(reason)) after \(String(format: "%.1f", capture.secondsCaptured))s, "
            + "\(String(format: "%.1f", capture.secondsCapturedWhileBackgrounded))s of it backgrounded")
        publishHostState()
    }

    // MARK: - Command files (the durable channel)

    /// Drains `commands/` in sequence order. Called from the Darwin notification AND from
    /// the heartbeat, so the poll is the safety net that makes the notification optional.
    public func drainCommands() {
        guard let container = AppGroup.containerURL() else { return }
        let urls = (try? AppGroupIO.pendingCommandURLs(container: container)) ?? []
        for url in urls {
            guard let envelope = try? AppGroupIO.read(CommandPayload.self, from: url) else {
                log("discarding unreadable command file \(url.lastPathComponent)")
                try? FileManager.default.removeItem(at: url)
                continue
            }
            defer { try? FileManager.default.removeItem(at: url) }

            guard envelope.payload.sequence > lastSequence else {
                log("ignoring replayed command seq \(envelope.payload.sequence) (already at \(lastSequence))")
                continue
            }
            lastSequence = envelope.payload.sequence
            lastKnownOwner = envelope.owner

            if envelope.isExpired() {
                log("command seq \(envelope.payload.sequence) \(envelope.payload.action.rawValue) EXPIRED — refusing")
                writeResult(for: envelope, state: "expired", errorCode: "stale_request")
                continue
            }
            apply(envelope)
            commandsProcessed += 1
        }
    }

    private func apply(_ envelope: Envelope<CommandPayload>) {
        let requestID = envelope.requestID
        log("command seq \(envelope.payload.sequence): \(envelope.payload.action.rawValue)")

        switch envelope.payload.action {
        case .start:
            guard state != .interrupted, state != .expired else {
                // Honest refusal: the keyboard will show "Open Personal Flow".
                writeResult(for: envelope, state: "session_dead", errorCode: "session_dead")
                return
            }
            activeRequestID = requestID
            startCapture()
            writeResult(
                for: envelope,
                state: state == .recording ? "recording" : "failed",
                errorCode: state == .recording ? nil : "microphone_denied"
            )
        case .stop:
            stopCapture(reason: "keyboard stop")
            // The spike does not transcribe; Phase 3 replaces this placeholder text with
            // the daemon's response. What is being proven here is the round trip.
            writeResult(for: envelope, state: "done", text: "(0B spike: captured "
                        + String(format: "%.1f", capture.secondsCaptured) + "s)", errorCode: nil)
            activeRequestID = nil
        case .cancel:
            stopCapture(reason: "keyboard cancel")
            writeResult(for: envelope, state: "cancelled", errorCode: "cancelled")
            activeRequestID = nil
        }
    }

    private func writeResult(
        for command: Envelope<CommandPayload>,
        state resultState: String,
        text: String? = nil,
        errorCode: String?
    ) {
        guard let container = AppGroup.containerURL(), let requestID = command.requestID else { return }
        let now = Date()
        let envelope = Envelope(
            kind: .result,
            requestID: requestID,
            createdAt: now,
            expiresAt: now.addingTimeInterval(300),
            owner: command.owner,      // echo the keyboard's identity so it can verify ownership
            payload: ResultPayload(
                state: resultState, text: text, isPolished: false,
                source: "iphone_keyboard", errorCode: errorCode
            )
        )
        do {
            try AppGroupIO.write(envelope, to: AppGroup.resultURL(container: container, requestID: requestID))
            DarwinNotification.envelopeUpdated.post()
            log("result → \(resultState)\(errorCode.map { " (\($0))" } ?? "")")
        } catch {
            log("FAILED to write result: \(error.localizedDescription)")
        }
    }

    private func publishHostState() {
        memory = .current()
        guard let container = AppGroup.containerURL() else { return }
        let now = Date()
        let envelope = Envelope(
            kind: .hostState,
            requestID: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(30),
            owner: lastKnownOwner,
            payload: HostStatePayload(
                hostSessionID: hostSessionID,
                generation: generation,
                state: state,
                heartbeatAt: now,
                canCapture: state == .recording || state == .foregroundReady || state == .backgroundReady
            )
        )
        try? AppGroupIO.write(envelope, to: AppGroup.hostStateURL(container: container))
        DarwinNotification.envelopeUpdated.post()
    }

    // MARK: - Lifecycle, interruptions, heartbeat

    private func startHeartbeat() {
        heartbeat = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        // Keep the heartbeat running while the UI is being scrolled.
        RunLoop.main.add(heartbeat!, forMode: .common)
    }

    private func tick() {
        let snapshot = counters.snapshot()
        capture = snapshot
        drainCommands()          // poll backstop — a missed Darwin notification cannot lose a command
        publishHostState()
    }

    private func observeSystemNotifications() {
        let center = NotificationCenter.default

        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            // Read the value out here: a Notification is not Sendable, so carrying `note`
            // itself across the actor boundary is a Swift 6 data race.
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            MainActor.assumeIsolated {
                guard let self else { return }
                if AVAudioSession.InterruptionType(rawValue: raw) == .began {
                    self.engine.stop()
                    self.state = .interrupted
                    self.log("INTERRUPTED (phone call / Siri) — session marked dead, no auto-resume by design")
                    self.publishHostState()
                } else {
                    // Deliberately no resume. The contract says the keyboard shows an
                    // honest "open Personal Flow" state; a silent restart would lie about
                    // what was captured during the gap.
                    self.log("interruption ended — session stays dead until Anthony reopens the app")
                }
            }
        }

        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.state = .expired
                self.log("media services were RESET — session expired")
                self.publishHostState()
            }
        }

        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            MainActor.assumeIsolated {
                self?.log("audio route change (reason \(raw)); engine running: \(self?.engine.isRunning == true)")
            }
        }

        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.counters.setBackgrounded(true)
                if self.state == .foregroundReady { self.state = .backgroundReady }
                self.log("app backgrounded — capture running: \(self.engine.isRunning)")
                self.publishHostState()
            }
        }

        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.counters.setBackgrounded(false)
                if self.state == .backgroundReady { self.state = .foregroundReady }
                self.log("app foregrounded after \(String(format: "%.1f", self.capture.secondsCapturedWhileBackgrounded))s of background capture")
                self.publishHostState()
            }
        }

        for name in [DarwinNotification.recordStart, .recordStop, .recordCancel] {
            name.observe { [weak self] in
                Task { @MainActor in self?.drainCommands() }
            }
        }
    }

    // MARK: - Log

    public func log(_ text: String) {
        events.insert(Event(at: Date(), text: text), at: 0)
        if events.count > 200 { events.removeLast(events.count - 200) }
    }

    public func exportText() -> String {
        let formatter = ISO8601DateFormatter()
        let header = """
        Personal Flow — Phase 0B session host log
        host_session_id: \(hostSessionID)
        state: \(state.rawValue)   generation: \(generation)
        app_group: \(appGroup.availability.rawValue) \(appGroup.containerPath ?? "-")
        commands_processed: \(commandsProcessed)
        capture: \(String(format: "%.1f", capture.secondsCaptured))s total, \
        \(String(format: "%.1f", capture.secondsCapturedWhileBackgrounded))s backgrounded, \
        \(capture.framesCaptured) frames @ \(Int(capture.sampleRate)) Hz
        memory: \(memory.summary)

        """
        return header + events.reversed().map { "\(formatter.string(from: $0.at))  \($0.text)" }.joined(separator: "\n")
    }
}

/// Lock-guarded counters written from the realtime audio thread and read from the main
/// actor. Deliberately not an actor — an actor hop is not allowed in an audio tap.
private final class CaptureCounters: @unchecked Sendable {
    private let lock = NSLock()
    private var frames: UInt64 = 0
    private var backgroundFrames: UInt64 = 0
    private var sampleRate: Double = 0
    private var lastBufferAt: Date?
    private var isBackgrounded = false

    func reset(sampleRate: Double) {
        lock.lock(); defer { lock.unlock() }
        frames = 0; backgroundFrames = 0; lastBufferAt = nil
        self.sampleRate = sampleRate
    }

    func add(frames count: UInt64) {
        lock.lock(); defer { lock.unlock() }
        frames += count
        if isBackgrounded { backgroundFrames += count }
        lastBufferAt = Date()
    }

    func setBackgrounded(_ value: Bool) {
        lock.lock(); defer { lock.unlock() }
        isBackgrounded = value
    }

    func snapshot() -> SessionHost.CaptureStats {
        lock.lock(); defer { lock.unlock() }
        let rate = sampleRate > 0 ? sampleRate : 1
        return SessionHost.CaptureStats(
            framesCaptured: frames,
            secondsCaptured: Double(frames) / rate,
            secondsCapturedWhileBackgrounded: Double(backgroundFrames) / rate,
            lastBufferAt: lastBufferAt,
            sampleRate: sampleRate
        )
    }
}
#endif
