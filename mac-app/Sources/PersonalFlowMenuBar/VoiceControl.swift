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
    /// What the question on the screen is about, and its words.
    private var target: MacControl.Checked?
    private var question = ""
    private var returnDownAt: Timestamp?
    private var appSwitch: (any NSObjectProtocol)?
    private var stream: (id: UUID, streamer: any RealtimeTranscriptionStreamer)?
    private var meter: Task<Void, Never>?
    private var limit: Task<Void, Never>?
    private var work: Task<Void, Never>?

    /// A question nobody answers goes away without doing anything.
    private static let patience: Duration = .seconds(12)
    private static let answerLimit: Duration = .seconds(15)
    /// An app that hangs must not keep dictation away.
    private static let runLimit: Duration = .seconds(5)

    init(recorder: AudioRecorder, coordinator: DictationCoordinator, pill: FlowBarPill, soundCues: SoundCuePlayer, directory: URL) {
        self.recorder = recorder
        self.coordinator = coordinator
        self.pill = pill
        self.soundCues = soundCues
        self.directory = directory
        // The yes counts when the key comes up. Let go of earlier, its repeats would reach the app in front.
        yesKey.onPress = { [weak self] down, time in
            guard let self else { return }
            if down {
                if self.returnDownAt == nil { self.returnDownAt = time }
            } else if let pressed = self.returnDownAt {
                self.returnDownAt = nil
                self.approve(at: pressed)
            }
        }
        mac.onLateFailure = { [weak self] message in
            FlowLog.event("control.refused")
            guard let self, !self.isBusy else { return }
            self.pill.showNotice(message)
        }
        appSwitch = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.distracted() }
        }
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
        // Whoever held it to talk must see that nothing was recorded.
        case .dismisses:
            cancel()
            pill.showNotice("Command cancelled.")
        case .mustWait: pill.showNotice(FlowGate.dictationBusyMessage)
        }
        return true
    }

    func released() { machine.released() }

    func approve() { approve(at: now) }

    private func approve(at time: Timestamp) {
        // Whatever covered the question also took away what the yes was for.
        guard case .asking(let id, _) = machine.state, pill.isShowing(question: question) else { return }
        send(.approve(requestID: id, at: time))
    }

    func distracted() { send(.distracted) }

    func cancel() { send(.cancel) }

    /// Ends a command that listens or asks, so that a dictation or a voice edit can start. Returns false while one is
    /// being carried out.
    func makeWay() -> Bool {
        send(.speechStarts)
        return !isBusy
    }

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
        case .run(let id, let command): run(id, command)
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
        let streamer = coordinator.startStreamingSession(keepsEveryVoice: true) { [weak self] partial in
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
                // The microphone is never on without the pill that says so.
                if !self.pill.isShowingControl { self.pill.showControl(appLabel: self.place?.name ?? "") }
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
            // Something else may be recording by now.
            guard let self, !Task.isCancelled else { streamer?.cancel(); return }
            let result = self.recorder.stopAndFinalize(requestID: id)
            self.soundCues.play(.stop)
            guard case .success(let recording) = result else {
                streamer?.cancel()
                // Half a command could be a different one.
                self.send(.failed(requestID: id, message: "The microphone cut out. Nothing was done."))
                return
            }
            do {
                let words = try await coordinator.transcribeSpokenCommand(
                    audioURL: url, durationMS: Int(recording.seconds * 1000), streamer: streamer)
                guard !Task.isCancelled else { return }
                self.send(.heard(requestID: id, words, bundleID: self.place?.bundleID))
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
        letGoOfReturn()
        if stream?.id == id {
            stream?.streamer.cancel()
            stream = nil
        }
        target = nil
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
                let checked = try await self.mac.check(command, in: place)
                guard !Task.isCancelled, case .asking(id, _) = self.machine.state else { return }
                self.returnDownAt = nil
                guard self.yesKey.register(KeyChord(keyCode: 36)) else {
                    // Return would go to the app instead of answering.
                    self.send(.failed(requestID: id, message: "Another app holds the Return key. Nothing was done."))
                    return
                }
                self.target = checked
                self.question = command.question(in: place?.name ?? "this app")
                self.pill.showControl(appLabel: place?.name ?? "", question: self.question)
                self.send(.questionShown(requestID: id, at: self.now))
                self.limit = self.after(Self.patience) { $0.cancel() }
            } catch {
                guard !Task.isCancelled else { return }
                self.send(.failed(requestID: id, message: (error as? MacControl.Failure)?.message ?? "Nothing was done."))
            }
        }
    }

    private func letGoOfReturn() {
        yesKey.unregister()
        returnDownAt = nil
    }

    private func run(_ id: UUID, _ command: VoiceCommand) {
        limit?.cancel()
        letGoOfReturn()
        let place = place, checked = target
        target = nil
        limit = after(Self.runLimit) { $0.send(.failed(requestID: id, message: "This took too long and was stopped.")) }
        work = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.mac.run(command, in: place, checked: checked)
                FlowLog.event("control.done")
                self.send(.finished(requestID: id))
            } catch {
                guard !(error is CancellationError) else { return }
                FlowLog.event("control.refused")
                self.send(.failed(requestID: id, message: (error as? MacControl.Failure)?.message ?? "Nothing was done."))
            }
        }
    }
}

private extension VoiceCommand {
    func question(in app: String) -> String {
        switch self {
        case .click(let name): "Click “\(name.shortened(to: 100))” in \(app)?"
        case .closeTab: "Close this tab in \(app)?"
        case .closeWindow: "Close this window of \(app)?"
        case .quit: "Quit \(app)?"
        case .redo: "Redo in \(app)?"
        case .paste: "Paste into \(app)?"
        case .type(let words): "Type “\(words.shortened(to: 100))” in \(app)?"
        case .press(let chord): "Press \(chord.displayName) in \(app)?"
        default: "Do this in \(app)?"
        }
    }
}

private extension String {
    /// A yes must show when it covers more than can be read.
    func shortened(to limit: Int) -> String { count > limit ? prefix(limit) + "…" : self }
}
