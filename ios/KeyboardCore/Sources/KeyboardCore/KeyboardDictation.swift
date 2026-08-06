#if os(iOS)
import AVFoundation
import Foundation
import Observation
import PersonalFlowContracts

/// Dictation, performed by the keyboard itself.
///
/// **This is what Phase 3B is.** Phase 3 built the keyboard as a remote control: it wrote a
/// command file, the container app recorded and uploaded, and the answer came back through
/// the App Group. That design existed to work around one sentence in PLAN.md's architecture
/// — *"keyboard extensions cannot record or launch the app"* — which was inherited from the
/// planning session and never tested. Anthony's own screenshot of another keyboard
/// mid-dictation, orange microphone dot lit and no app open, is the disproof. His verdict
/// was shorter: *"It just says to open it up to start a session."*
///
/// So the keyboard records and uploads. Tap, speak, tap. No session, no app trip.
///
/// What is kept from the old guardrail, absolutely: **no ML in the keyboard, ever.** An
/// extension has the tightest memory budget in the system, and a transcription model in it
/// would be jettisoned mid-sentence. Transcription is the Mac's job; this type only
/// captures audio and posts it.
///
/// What is deliberately given up: "never owns network retries". A *first* upload attempt
/// has to happen here — an extension that cannot upload cannot dictate without the app,
/// which is the entire complaint. **Retries are still the app's**: a recording that could
/// not be delivered stays in the shared spool, and `SessionHost` drains it later.
@MainActor
@Observable
public final class KeyboardDictation {

    /// The absolute ceiling on one recording. The daemon refuses longer audio anyway, and
    /// the cap *delivers* what was captured rather than throwing it away.
    public static let maximumSeconds: Double = 240

    /// Below this, there is nothing to transcribe and the daemon would only answer with an
    /// error. Saying so immediately is faster and truer than a round trip.
    public static let minimumSeconds: Double = 0.35

    public enum Phase: Equatable, Sendable {
        case idle
        /// Asking for the microphone, or starting the engine. Brief, but it is the window
        /// in which a permission sheet appears, so it has to be a state and not a lie.
        case preparing
        case recording
        case uploading
        case ready(Ready)
        /// Something went wrong. `retryable` decides whether the recording is still sitting
        /// in the spool waiting for the app, which changes what he should be told.
        case failed(message: String, keptForRetry: Bool)

        public struct Ready: Equatable, Sendable {
            public let text: String
            public let isPolished: Bool
            /// False when the document moved while he was speaking — then the text is
            /// offered on a button instead of typed straight in.
            public let mayAutoInsert: Bool
        }

        public var isBusy: Bool {
            switch self {
            case .preparing, .recording, .uploading: return true
            default: return false
            }
        }
    }

    /// Why dictation is unavailable at all, as opposed to merely having failed once.
    public enum Blocker: Equatable, Sendable {
        case fullAccessOff
        case appGroupUnavailable(String)
        case notPaired
        case microphoneDenied

        public var message: String {
            switch self {
            case .fullAccessOff:
                return "Turn on Full Access for Personal Flow in Settings"
            case .appGroupUnavailable:
                return "Shared storage unavailable"
            case .notPaired:
                return "Open Personal Flow and pair this iPhone with your Mac"
            case .microphoneDenied:
                return "Allow the microphone in Settings › Personal Flow"
            }
        }
    }

    public private(set) var phase: Phase = .idle
    public private(set) var blocker: Blocker?
    public private(set) var recordedSeconds: Double = 0
    public private(set) var inputLevel: Float = 0
    public private(set) var routeName: String?
    public private(set) var memory: MemoryProbe = .current()

    /// Whether the mic control should do anything. A previous failure must NOT disable it —
    /// the state a person most wants to retry from is the one that just failed. (Phase 3
    /// review lesson, kept.)
    public var allowsDictation: Bool {
        switch blocker {
        case .fullAccessOff, .appGroupUnavailable: return false
        default: return !phase.isBusy
        }
    }

    private let instanceID: UUID
    private let hasFullAccess: Bool
    private let appGroupProbe: AppGroup.Probe
    private let container: URL?
    private let credentials: DeviceCredentials
    private let client: DictateClient
    private let spool: DictationSpool?
    private let recorder: DictationRecorder
    private var ticker: Timer?
    private var activeRequestID: UUID?
    private var revisionAtStart = 0
    /// Supplied by the view controller: bumped whenever the field or the cursor moves.
    private let documentRevision: @MainActor () -> Int

    public init(
        instanceID: UUID,
        hasFullAccess: Bool,
        appGroup: AppGroup.Probe,
        credentials: DeviceCredentials = DeviceCredentials(),
        transport: HTTPTransport = URLSessionTransport(),
        documentRevision: @escaping @MainActor () -> Int
    ) {
        self.instanceID = instanceID
        self.hasFullAccess = hasFullAccess
        self.appGroupProbe = appGroup
        self.credentials = credentials
        self.client = DictateClient(credentials: credentials, transport: transport)
        self.recorder = DictationRecorder(policy: .keyboard)
        self.documentRevision = documentRevision

        let container = appGroup.isUsable ? AppGroup.containerURL() : nil
        self.container = container
        self.spool = container.map { DictationSpool(directory: AppGroup.keyboardSpoolURL(container: $0)) }

        if !hasFullAccess {
            blocker = .fullAccessOff
        } else if !appGroup.isUsable {
            blocker = .appGroupUnavailable(appGroup.detail ?? appGroup.availability.rawValue)
        } else if credentials.token == nil {
            // Reachable two ways, and they look identical from here: he has never paired,
            // or the shared Keychain access group did not survive signing. The app's
            // "Finish setup" card tells the two apart, using `canReadCredentials` below.
            blocker = .notPaired
        } else if DictationRecorder.microphoneStatus() == .denied {
            blocker = .microphoneDenied
        }

        writeKeyboardState(appGroup: appGroup)
    }

    // MARK: - The three actions

    public func start() {
        // Pairing happens in the app, in another process, while this instance is alive and
        // remembering that it was not paired. Re-reading the Keychain costs microseconds
        // and is the difference between "pair it, come back, it works" and "pair it, come
        // back, switch keyboards away and back again, then it works".
        if blocker == .notPaired, credentials.token != nil { blocker = nil }
        guard allowsDictation, let spool else { return }
        phase = .preparing
        revisionAtStart = documentRevision()

        Task { @MainActor in
            // Undetermined only ever happens once, and only if the app has not already
            // asked. Asking from here is what makes the keyboard usable on a fresh install
            // without a trip to the app.
            if DictationRecorder.microphoneStatus() == .undetermined {
                _ = await DictationRecorder.requestMicrophone()
            }
            guard DictationRecorder.microphoneStatus() == .granted else {
                blocker = .microphoneDenied
                phase = .failed(message: Blocker.microphoneDenied.message, keptForRetry: false)
                return
            }
            blocker = blocker == .microphoneDenied ? nil : blocker

            let requestID = UUID()
            do {
                try recorder.startEngine()
                try recorder.beginRecording(to: spool.audioURL(for: requestID))
            } catch {
                recorder.stopEngine()
                let message = (error as? DictationRecorder.RecorderError)?.errorDescription
                    ?? error.localizedDescription
                phase = .failed(message: message, keptForRetry: false)
                return
            }

            activeRequestID = requestID
            routeName = recorder.inputRouteName
            recordedSeconds = 0
            inputLevel = 0
            phase = .recording
            startTicking()
        }
    }

    /// Stop and send. The audio is on disk before a single byte is uploaded — the spool
    /// refuses to describe a recording that is not there — so a failure here loses nothing.
    public func finish() {
        guard case .recording = phase, let spool, let requestID = activeRequestID else { return }
        stopTicking()

        guard let captured = recorder.finishRecording() else {
            recorder.stopEngine()
            phase = .failed(message: "Nothing was recorded.", keptForRetry: false)
            activeRequestID = nil
            return
        }
        // The engine is stopped and the session deactivated immediately, so the orange
        // microphone indicator goes out the moment he stops speaking rather than staying
        // lit for as long as the keyboard is on screen.
        recorder.stopEngine()

        guard captured.seconds >= Self.minimumSeconds else {
            try? FileManager.default.removeItem(at: captured.url)
            phase = .failed(message: "That was too short to transcribe.", keptForRetry: false)
            activeRequestID = nil
            return
        }

        let request = DictateRequest(
            requestID: requestID,
            source: .iPhoneKeyboard,
            audioFilename: captured.url.lastPathComponent,
            createdAt: Date(),
            // 0 = "wait for the polish". There is no cursor blinking behind a keyboard the
            // way there is behind a Mac paste, and polished text is the product.
            polishDeadlineMS: 0
        )
        do {
            try spool.enqueue(request)
        } catch {
            phase = .failed(message: "The recording could not be saved.", keptForRetry: false)
            activeRequestID = nil
            return
        }

        phase = .uploading
        memory = .current()
        Task { @MainActor in await upload(request, seconds: captured.seconds, spool: spool) }
    }

    public func cancel() {
        stopTicking()
        if recorder.isRecording { recorder.cancelRecording() }
        recorder.stopEngine()
        if let spool, let requestID = activeRequestID { spool.complete(requestID) }
        activeRequestID = nil
        phase = .idle
    }

    /// Called by the view once the text has been put in the document (or thrown away).
    public func clearResult() {
        activeRequestID = nil
        phase = .idle
    }

    // MARK: - Upload

    private func upload(_ request: DictateRequest, seconds: Double, spool: DictationSpool) async {
        let audioURL = spool.audioURL(for: request.requestID)
        guard let audio = try? Data(contentsOf: audioURL) else {
            phase = .failed(message: "The recording could not be read.", keptForRetry: false)
            activeRequestID = nil
            return
        }
        let spooled = spool.entry(for: request.requestID) ?? SpooledDictation(request: request)

        do {
            let response = try await client.dictate(spooled, audio: audio, audioSeconds: seconds)
            spool.complete(request.requestID)
            phase = .ready(.init(
                text: response.text,
                isPolished: response.polished,
                // If the field or the cursor moved while he was speaking, the text is
                // offered on a button instead of typed in. A spurious downgrade costs one
                // tap; a missed one puts his words somewhere he was not looking.
                mayAutoInsert: documentRevision() == revisionAtStart
            ))
            memory = .current()
        } catch let error as DictateError {
            spool.recordAttempt(request.requestID, errorCode: error.code)
            if error.retryable {
                // Left in the shared spool on purpose. The app drains it — that is the half
                // of the old guardrail that survives — so this is "not lost", not "failed".
                DarwinNotification.envelopeUpdated.post()
                phase = .failed(
                    message: shortMessage(for: error) + " — saved, Personal Flow will send it",
                    keptForRetry: true
                )
            } else {
                spool.complete(request.requestID)
                if error.code == "unauthorized" { blocker = .notPaired }
                phase = .failed(message: shortMessage(for: error), keptForRetry: false)
            }
        } catch {
            spool.recordAttempt(request.requestID, errorCode: "invalid_response")
            phase = .failed(message: "The Mac's answer could not be read — saved", keptForRetry: true)
        }
        activeRequestID = nil
        // Re-measure and rewrite the state file HERE, not at launch. The extension memory
        // gate has to be judged on a keyboard that has just recorded and posted a
        // multipart body — measuring a keyboard that has only ever typed would be
        // benchmark theatre, and this project has a guardrail against exactly that.
        recordMemoryHighWaterMark()
    }

    /// A keyboard has one short line of status. The taxonomy's own messages are precise and
    /// far too long for it, so each code becomes the shortest sentence that still says what
    /// to do; anything unrecognised falls through to the raw code, which beats a generic
    /// "something went wrong" that hides which code it was.
    private func shortMessage(for error: DictateError) -> String {
        switch error.code {
        case "unauthorized": return "Pair this iPhone in Personal Flow"
        case "daemon_unreachable", "network_unreachable": return "Can't reach the Mac"
        case "busy_timeout": return "The Mac didn't answer"
        case "asr_failure", "audio_corrupt": return "That recording couldn't be read"
        case "invalid_response": return "The Mac's answer could not be read"
        default: return error.message
        }
    }

    // MARK: - Ticking

    /// Drives the level meter and the elapsed counter, and enforces the hard cap. 10 Hz is
    /// enough for a meter to look alive and cheap enough not to matter in an extension.
    private func startTicking() {
        stopTicking()
        let timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, case .recording = self.phase else { return }
                self.recordedSeconds = self.recorder.recordedSeconds
                self.inputLevel = self.recorder.inputLevel
                if self.recordedSeconds >= Self.maximumSeconds {
                    // Deliver what was captured. Throwing away four minutes of speech
                    // because it hit a limit would be the worst possible reading of a cap.
                    self.finish()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicking() {
        ticker?.invalidate()
        ticker = nil
    }

    // MARK: - Telling the app what only the keyboard knows

    /// `hasFullAccess` is readable only from inside the extension, and whether the shared
    /// Keychain group survived signing is only provable by trying to read it from here. The
    /// app needs both to show an honest "Finish setup" card, so they are written down.
    private func writeKeyboardState(appGroup: AppGroup.Probe? = nil) {
        let appGroup = appGroup ?? appGroupProbe
        guard let container else { return }
        let now = Date()
        let probe = MemoryProbe.current()
        let envelope = Envelope(
            kind: .keyboardState,
            requestID: nil,
            createdAt: now,
            expiresAt: now.addingTimeInterval(30 * 24 * 60 * 60),
            owner: Owner(keyboardInstanceID: instanceID, generation: 0),
            payload: KeyboardStatePayload(
                hasFullAccess: hasFullAccess,
                appGroupUsable: appGroup.isUsable,
                canReadCredentials: credentials.token != nil,
                seenAt: now,
                memoryUsedMB: probe.physFootprintMB,
                memoryAvailableMB: probe.availableMB ?? 0
            )
        )
        try? AppGroupIO.write(envelope, to: AppGroup.keyboardStateURL(container: container))
        DarwinNotification.envelopeUpdated.post()
    }

    /// Re-measures and rewrites the state file, so the number the app shows under
    /// Settings › Keyboard is the footprint after a real dictation rather than at launch.
    public func recordMemoryHighWaterMark() {
        memory = .current()
        writeKeyboardState()
    }
}
#endif
