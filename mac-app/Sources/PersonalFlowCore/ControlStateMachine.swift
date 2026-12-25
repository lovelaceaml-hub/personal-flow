import Foundation

/// One spoken command: listen, understand, ask when needed, act. No clock, no microphone, no screen.
///
/// It is apart from `DictationStateMachine` for the same reason `CommandStateMachine` is: nothing here may ever reach
/// the path that pastes. The microphone is on for one command only, and every way out of listening turns it off.
public enum ControlState: Equatable, Sendable {
    case idle
    case listening(requestID: UUID)
    /// The recording is being closed and turned into words.
    case understanding(requestID: UUID)
    /// Waits for a click or Return. Speech cannot answer.
    case asking(requestID: UUID, VoiceCommand)
    /// Being carried out. Looking for a button takes a moment, and Esc still stops it.
    case running(requestID: UUID)
}

public enum ControlEffect: Equatable, Sendable {
    case startListening(requestID: UUID)
    case armLimit(requestID: UUID, deadline: Timestamp)
    case transcribe(requestID: UUID)
    /// Stops the microphone and the request, and deletes the sound file.
    case drop(requestID: UUID)
    case ask(requestID: UUID, VoiceCommand)
    case run(requestID: UUID, VoiceCommand)
    case tell(String)
    case hidePill
}

public enum ControlEvent: Sendable {
    case start(at: Timestamp)
    /// The microphone level, about ten times a second.
    case level(Float, at: Timestamp)
    case stop(at: Timestamp)
    case limitReached(requestID: UUID)
    /// `bundleID` is the app the command is for.
    case heard(requestID: UUID, String, bundleID: String?)
    case failed(requestID: UUID, message: String)
    /// The question can be read now.
    case questionShown(requestID: UUID, at: Timestamp)
    case approve(requestID: UUID, at: Timestamp)
    /// Typing, a click elsewhere or another app in front. Whoever goes on working did not say yes.
    case distracted
    /// A key for dictation or a voice edit went down. What is about to be said matters more than a command.
    case speechStarts
    case finished(requestID: UUID)
    case cancel
}

public struct ControlStateMachine: Sendable {
    public struct Timing: Sendable {
        /// Silence after speech that ends the command.
        public var pause: TimeInterval = 1.0
        /// Without a word, the microphone goes off again.
        public var patience: TimeInterval = 5
        public var longest: TimeInterval = 15
        /// Quieter than this is never speech.
        public var speechLevel: Float = 0.05
        /// Neither is anything below this part of the loudest moment, so a noisy room does not keep it open.
        public var speechShare: Float = 0.3
        /// The start sound reaches the microphone too.
        public var startSound: TimeInterval = 0.5
        /// A yes sooner than this was meant for something else, such as a late click to stop.
        public var readingTime: TimeInterval = 0.7
        /// Presses that follow each other this fast are one press.
        public var burst: TimeInterval = 0.5
        public init() {}
    }

    public private(set) var state: ControlState = .idle
    private let timing: Timing
    private let makeRequestID: @Sendable () -> UUID
    private var startedAt: Timestamp = 0
    private var lastSpeechAt: Timestamp?
    private var loudest: Float = 0
    private var spokeEarly = false
    private var shownAt: Timestamp?
    private var lastPressAt: Timestamp?
    private var isPressed = false

    public init(timing: Timing = Timing(), makeRequestID: @escaping @Sendable () -> UUID = { UUID() }) {
        self.timing = timing
        self.makeRequestID = makeRequestID
    }

    public var isBusy: Bool { state != .idle }

    public var requestID: UUID? {
        switch state {
        case .idle: nil
        case .listening(let id), .understanding(let id), .asking(let id, _), .running(let id): id
        }
    }

    public enum Press: Equatable, Sendable {
        /// Nothing listens, so the press belongs to whoever starts something with it.
        case free
        /// A repeat, or the rest of a double click.
        case ignored
        case endsListening
        /// It does not answer the question. The yes is Return or the button in the pill.
        case dismisses
        /// Something is being carried out. It is over in a moment, and Esc stops it.
        case mustWait
    }

    /// What a press of a trigger means while a command is under way.
    public mutating func press(at now: Timestamp) -> Press {
        if let lastPressAt, now - lastPressAt < timing.burst || (isPressed && now - lastPressAt < DictationTiming.slowestRepeat) {
            self.lastPressAt = now
            return .ignored
        }
        guard isBusy else { return .free }
        lastPressAt = now
        isPressed = true
        return switch state {
        case .listening: .endsListening
        case .running: .mustWait
        case .idle, .understanding, .asking: .dismisses
        }
    }

    public mutating func released() { isPressed = false }

    public mutating func handle(_ event: ControlEvent) -> [ControlEffect] {
        switch event {
        case .start(let now):
            guard state == .idle else { return [] }
            let id = makeRequestID()
            state = .listening(requestID: id)
            startedAt = now
            lastSpeechAt = nil
            loudest = 0
            spokeEarly = false
            shownAt = nil
            // The press that started it is still down.
            lastPressAt = now
            isPressed = true
            return [.startListening(requestID: id), .armLimit(requestID: id, deadline: now + timing.longest)]

        case .level(let level, let now):
            guard case .listening(let id) = state else { return [] }
            loudest = max(loudest, level)
            if level >= max(timing.speechLevel, loudest * timing.speechShare) {
                if now - startedAt < timing.startSound { spokeEarly = true } else { lastSpeechAt = now }
            }
            if let lastSpeechAt { return now - lastSpeechAt >= timing.pause ? finish(id) : [] }
            guard now - startedAt >= timing.patience else { return [] }
            // It was the start sound, or one quick word. Only the words can tell.
            if spokeEarly { return finish(id) }
            state = .idle
            return [.drop(requestID: id), .tell("Heard nothing.")]

        case .stop:
            guard case .listening(let id) = state else { return [] }
            return finish(id)

        case .limitReached(let id):
            guard state == .listening(requestID: id) else { return [] }
            return finish(id)

        case .heard(let id, let words, let bundleID):
            guard state == .understanding(requestID: id) else { return [] }
            guard let command = VoiceCommandRules.command(from: words) else {
                state = .idle
                let heard = words.trimmingCharacters(in: .whitespacesAndNewlines)
                return [.drop(requestID: id), .tell(heard.isEmpty ? "Heard nothing." : "No command: “\(heard.prefix(60))”")]
            }
            switch VoiceCommandPolicy.risk(of: command, inFront: bundleID) {
            case .runsAtOnce:
                state = .running(requestID: id)
                return [.drop(requestID: id), .hidePill, .run(requestID: id, command)]
            case .asks:
                state = .asking(requestID: id, command)
                return [.drop(requestID: id), .ask(requestID: id, command)]
            }

        case .failed(let id, let message):
            guard requestID == id else { return [] }
            state = .idle
            return [.drop(requestID: id), .tell(message)]

        case .questionShown(let id, let now):
            if case .asking(id, _) = state { shownAt = now }
            return []

        case .approve(let id, let now):
            guard case .asking(id, let command) = state, let shownAt, now - shownAt >= timing.readingTime else { return [] }
            state = .running(requestID: id)
            return [.hidePill, .run(requestID: id, command)]

        case .distracted:
            guard case .asking(let id, _) = state else { return [] }
            state = .idle
            return [.drop(requestID: id), .hidePill]

        case .speechStarts:
            // What is being carried out cannot be taken back halfway. That is over in a moment.
            if case .running = state { return [] }
            return handle(.cancel)

        case .finished(let id):
            if state == .running(requestID: id) { state = .idle }
            return []

        case .cancel:
            guard let id = requestID else { return [] }
            state = .idle
            return [.drop(requestID: id), .hidePill]
        }
    }

    private mutating func finish(_ id: UUID) -> [ControlEffect] {
        state = .understanding(requestID: id)
        return [.transcribe(requestID: id)]
    }
}
