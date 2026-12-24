import AppKit
import PersonalFlowContracts
import PersonalFlowCore

/// Runs one spoken command from the double click to the action. The sound goes to the same speech service as a
/// dictation, is deleted as soon as the words are back, and neither is kept or logged.
@MainActor
final class VoiceControl {
    private var machine = ControlStateMachine()
    private let recorder: AudioRecorder
    private let coordinator: DictationCoordinator
    private let pill: FlowBarPill
    private let soundCues: SoundCuePlayer
    private let mac = MacControl()
    private let directory: URL
    /// Held only while a question is open, so the yes does not also reach the app in front.
    private let yesKey = MappedShortcut(id: 2)

    var onChange: (() -> Void)?
    private var place: MacControl.Place?
    private var stream: (id: UUID, streamer: any RealtimeTranscriptionStreamer)?
    private var meter: Task<Void, Never>?
    private var limit: Task<Void, Never>?
    private var work: Task<Void, Never>?

    /// A question nobody answers goes away without doing anything.
    private static let patience: Duration = .seconds(12)
    private static let answerLimit: Duration = .seconds(15)

    init(recorder: AudioRecorder, coordinator: DictationCoordinator, pill: FlowBarPill, soundCues: SoundCuePlayer, directory: URL) {
        self.recorder = recorder
        self.coordinator = coordinator
        self.pill = pill
        self.soundCues = soundCues
        self.directory = directory
        yesKey.onPress = { [weak self] down, _ in if down { self?.approve() } }
    }

    var isBusy: Bool { machine.isBusy }

    func start(at time: Timestamp) {
        place = MacControl.place()
        send(.start(at: time))
    }

    /// Returns true when the press was for a command that is under way, or the rest of one that just was.
    func press(at time: Timestamp) -> Bool {
        switch machine.press(at: time) {
        case .free: return false
        case .ignored: break
        case .endsListening: send(.stop(at: time))
        case .dismisses: cancel()
        }
        return true
    }

    func released() { machine.released() }

    func approve() {
        guard case .asking(let id, _) = machine.state else { return }
        send(.approve(requestID: id, at: now))
    }

    func cancel() { send(.cancel) }

    private var now: Timestamp { ProcessInfo.processInfo.systemUptime }

    private func url(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString.lowercased() + ".wav") }

    private func send(_ event: ControlEvent) {
        let wasBusy = machine.isBusy
        for effect in machine.handle(event) { apply(effect) }
        if machine.isBusy != wasBusy { onChange?() }
    }

    private func apply(_ effect: ControlEffect) {
        switch effect {
        case .startListening(let id): listen(id)
        case .armLimit(let id, let deadline):
            limit = after(.seconds(max(0, deadline - now))) { $0.send(.limitReached(requestID: id)) }
        case .transcribe(let id): transcribe(id)
        case .drop(let id): drop(id)
        case .ask(let id, let command): ask(id, command)
        case .run(let command): run(command)
        case .tell(let message): pill.showToast(message, isError: true, duration: 3.5)
        case .hidePill: pill.hide()
        }
    }

    private func after(_ delay: Duration, _ act: @escaping @MainActor (VoiceControl) -> Void) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            act(self)
        }
    }

    private func listen(_ id: UUID) {
        FlowLog.event("control.started")
        pill.updateLiveTranscript("")
        let relay = ChunkRelay()
        do {
            try recorder.start(requestID: id, url: url(id)) { relay.enqueue($0) }
        } catch {
            let message = error.localizedDescription
            Task { @MainActor [weak self] in self?.send(.failed(requestID: id, message: message)) }
            return
        }
        soundCues.play(.start)
        pill.showControl(appLabel: place?.name ?? "")
        let streamer = coordinator.startStreamingSession { [weak self] partial in
            Task { @MainActor in
                guard let self, self.stream?.id == id else { return }
                self.pill.updateLiveTranscript(partial)
            }
        }
        stream = streamer.map { (id, $0) }
        relay.connect(streamer)
        meter = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, case .listening(id) = self.machine.state {
                let level = self.recorder.currentLevel
                self.pill.pushLevel(level)
                self.send(.level(level, at: self.now))
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private func transcribe(_ id: UUID) {
        limit?.cancel()
        meter?.cancel()
        pill.showProcessing("Understanding…")
        let streamer = stream?.id == id ? stream?.streamer : nil
        stream = nil
        let coordinator = coordinator, url = url(id)
        limit = after(Self.answerLimit) { $0.send(.failed(requestID: id, message: "This took too long. Nothing was done.")) }
        work = Task { @MainActor [weak self] in
            guard let self else { return }
            let result = self.recorder.stopAndFinalize(requestID: id)
            self.soundCues.play(.stop)
            guard case .success = result else {
                streamer?.cancel()
                // Half a command could be a different one.
                self.send(.failed(requestID: id, message: "The microphone cut out. Nothing was done."))
                return
            }
            do {
                let words = try await coordinator.transcribeSpokenCommand(audioURL: url, streamer: streamer)
                guard !Task.isCancelled else { return }
                self.send(.heard(requestID: id, words))
            } catch {
                guard !Task.isCancelled else { return }
                let silent = (error as? CloudError)?.code == "no_speech"
                self.send(.failed(requestID: id, message: silent ? "Heard nothing." : "The command could not be understood. Nothing was done."))
            }
        }
    }

    private func drop(_ id: UUID) {
        meter?.cancel()
        limit?.cancel()
        work?.cancel()
        yesKey.unregister()
        if stream?.id == id {
            stream?.streamer.cancel()
            stream = nil
        }
        recorder.discard(requestID: id)
        try? FileManager.default.removeItem(at: url(id))
    }

    private func ask(_ id: UUID, _ command: VoiceCommand) {
        let place = place
        pill.showProcessing("Looking…")
        // The question is only shown for something that is there.
        work = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.mac.check(command, in: place)
                guard !Task.isCancelled, case .asking(id, _) = self.machine.state else { return }
                self.pill.showControl(appLabel: place?.name ?? "", question: command.question(in: place?.name ?? "this app"))
                self.yesKey.register(KeyChord(keyCode: 36))
                self.send(.questionShown(requestID: id, at: self.now))
                self.limit = self.after(Self.patience) { $0.cancel() }
            } catch {
                self.send(.failed(requestID: id, message: (error as? MacControl.Failure)?.message ?? "Nothing was done."))
            }
        }
    }

    private func run(_ command: VoiceCommand) {
        limit?.cancel()
        yesKey.unregister()
        let place = place
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.mac.run(command, in: place)
                FlowLog.event("control.done")
            } catch {
                FlowLog.event("control.refused")
                self.pill.showToast((error as? MacControl.Failure)?.message ?? "Nothing was done.", isError: true, duration: 4)
            }
        }
    }
}

private extension VoiceCommand {
    func question(in app: String) -> String {
        switch self {
        case .click(let name): "Click “\(name.prefix(40))” in \(app)?"
        case .closeTab: "Close this tab in \(app)?"
        case .closeWindow: "Close this window of \(app)?"
        case .quit: "Quit \(app)?"
        case .press(let chord): "Press \(chord.displayName) in \(app)?"
        default: "Do this in \(app)?"
        }
    }
}
