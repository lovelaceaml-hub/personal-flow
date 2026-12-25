import Foundation

/// One iPhone dictation that goes on while the person changes apps.
///
/// Either the app records it, or a keyboard whose recording went on after it was hidden. Whoever records and the
/// keyboards that show it run in separate processes and meet in one small file, `ContinuousDictationStore`.
/// Only the recorder closes the audio. Only a keyboard types the words, and only after Finish was tapped in it.
public struct ContinuousDictation: Codable, Equatable, Sendable {
    public static let enabledSetting = "keyboard.continuous_dictation"
    /// Somebody switched it off. A setting that cannot be read right now does not end a recording.
    public static func isSwitchedOff(in database: FlowDatabase) -> Bool { database.getSetting(enabledSetting) == "false" }
    /// The longest dictation the app records. Nobody may be watching, so it always ends by itself. Transcribing this much
    /// also still fits the keyboard's two minute limit (`DictationCoordinator.timeLimit`).
    public static let maxSeconds: Double = 300
    /// The longest recording of a keyboard, also while it is hidden.
    public static let keyboardMaxSeconds: Double = 234
    /// This long before the end the keyboard and the Live Activity say that it is near.
    static let warningTime: Double = 30

    public static func limit(byKeyboard: Bool) -> Double { byKeyboard ? keyboardMaxSeconds : maxSeconds }
    public static func isNearEnd(_ seconds: Double, byKeyboard: Bool) -> Bool { seconds >= limit(byKeyboard: byKeyboard) - warningTime }
    public static func endsSoon(byKeyboard: Bool) -> String {
        let end = Int(limit(byKeyboard: byKeyboard))
        return "Ends at \(end / 60):" + (end % 60 < 10 ? "0" : "") + "\(end % 60)"
    }
    /// The app opens the microphone only for a request this fresh.
    static let requestLifetime: TimeInterval = 15
    /// The recorder reports several times a second. Without a report for this long, it is gone.
    static let silenceLimit: TimeInterval = 5
    /// A keyboard says how an earlier dictation ended only while that is still news.
    static let newsLifetime: TimeInterval = 15 * 60
    /// How long the keyboard that asked has the recording to itself.
    static let handoverTime: TimeInterval = 3

    public enum Phase: String, Codable, Sendable {
        /// A keyboard asked for it. The microphone is off.
        case requested
        case recording
        /// A keyboard asked the app to finish or to cancel. The microphone may still be on.
        case finishing, cancelling
        /// Finished as asked, saved in Today, and waiting for the keyboard that asked.
        case ready
        /// Ended in any other way. Nothing is typed by itself.
        case ended
    }

    public enum Ending: String, Codable, Sendable {
        case stopped, interrupted, limit, appClosed, iPhoneStopped, tooQuiet, noSpeech, notStarted, notSaved

        /// For the keyboard, where there is room for a few words.
        public func message(saved: Bool) -> String {
            let reason = switch self {
            case .stopped: "Dictation stopped."
            case .interrupted: "The mic was interrupted."
            case .limit: "Dictation reached its time limit."
            case .appClosed: "Personal Flow was closed."
            case .iPhoneStopped: "iPhone stopped the recording."
            case .tooQuiet: "Very quiet recording."
            case .noSpeech: "Didn’t hear any speech."
            case .notStarted: "The mic could not start."
            // The file stays, and the app adds recordings without a record by itself (`orphanRecordingGrace`).
            case .notSaved: "Not saved yet. Look in Today in 15 minutes."
            }
            return saved ? reason + " Saved in Today." : reason
        }
    }

    public let id: String
    public internal(set) var phase: Phase
    /// When the phase last changed.
    var changedAt: Date
    /// The recorder's last sign of life.
    var seenAt: Date
    /// A keyboard records it, not the app.
    public internal(set) var byKeyboard = false
    /// Set while a keyboard's recording goes on and no keyboard shows it.
    var away: Away?

    struct Away: Codable, Equatable, Sendable {
        let since: Date
        /// How long the recording was then.
        let seconds: Double
    }
    /// The style a keyboard picked for it.
    public internal(set) var styleID: String?
    public internal(set) var level: Float = 0
    public internal(set) var seconds: Double = 0
    public internal(set) var ending: Ending?
    /// The audio is in Today under `id`.
    public internal(set) var isSaved = false
    /// False when part of the audio is missing, so the words wait for a look.
    public internal(set) var isComplete = true

    /// Somebody has the microphone, or is just closing it.
    public var isLive: Bool { phase == .recording || phase == .finishing || phase == .cancelling }

    /// A keyboard's recording that no keyboard shows, so the app shows it.
    public var isAway: Bool { isLive && away != nil }

    func isAbandoned(at now: Date) -> Bool { isLive && now.timeIntervalSince(seenAt) > Self.silenceLimit }
}

/// How much sound arrived while a keyboard's recording went on without its keyboard. Only numbers, because only a
/// real iPhone can show what iOS allows there.
public struct HiddenSound: Codable, Equatable, Sendable {
    public let at: Date
    /// Seconds until a keyboard showed it again, or until it ended.
    public let away: Double
    /// Seconds of sound that arrived in that time.
    public let sound: Double
    /// Nil when it was still running.
    public let ending: ContinuousDictation.Ending?
}

/// The file the app and the keyboards share. Every change is one read and one write under a file lock, so
/// two processes never act on the same recording. It holds no words.
public struct ContinuousDictationStore: Sendable {
    public enum StoreError: Error { case locked, busy }

    private let file: URL
    private let lockFile: URL
    private let hiddenFile: URL

    public init(directory: URL) {
        file = directory.appendingPathComponent("continuous-dictation.json")
        lockFile = directory.appendingPathComponent("continuous-dictation.lock")
        hiddenFile = directory.appendingPathComponent("hidden-sound.json")
    }

    public init(database: FlowDatabase) {
        self.init(directory: database.recordingsDirectory.deletingLastPathComponent())
    }

    public var current: ContinuousDictation? {
        (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(ContinuousDictation.self, from: $0) }
    }

    /// The last 20 times a recording went on without its keyboard, oldest first.
    public var hiddenSound: [HiddenSound] {
        (try? Data(contentsOf: hiddenFile)).flatMap { try? JSONDecoder().decode([HiddenSound].self, from: $0) } ?? []
    }

    // MARK: - Keyboard

    /// Asks the app to record. Returns nil while another one is live.
    public func request(styleID: String? = nil, now: Date = Date()) throws -> ContinuousDictation? {
        try change { state in
            // One whose app is gone still holds speech, so it is rescued before a new one replaces it.
            guard state?.isLive != true else { return nil }
            state = ContinuousDictation(id: UUID().uuidString.lowercased(), phase: .requested,
                                        changedAt: now, seenAt: now, styleID: styleID)
            return state
        }
    }

    /// Takes back a request the app never answered.
    public func withdrawRequest(_ id: String) {
        _ = try? change { state in if state?.id == id, state?.phase == .requested { state = nil } }
    }

    /// A keyboard shows it again.
    public func watch(_ id: String, now: Date = Date()) {
        _ = try? change { state in
            guard var next = state, next.id == id, next.isLive else { return }
            note(&next, now: now, ending: nil)
            state = next
        }
    }

    /// The keyboard that showed it hides.
    public func leave(_ id: String, now: Date = Date()) {
        _ = try? change { state in
            guard var next = state, next.id == id, next.phase == .recording, next.byKeyboard else { return }
            next.away = .init(since: now, seconds: next.seconds)
            state = next
        }
    }

    /// Runs under the lock.
    private func note(_ state: inout ContinuousDictation, now: Date, ending: ContinuousDictation.Ending?) {
        guard let away = state.away else { return }
        state.away = nil
        let news = HiddenSound(at: away.since, away: now.timeIntervalSince(away.since),
                               sound: max(0, state.seconds - away.seconds), ending: ending)
        guard let data = try? JSONEncoder().encode(Array((hiddenSound + [news]).suffix(20))) else { return }
        try? data.write(to: hiddenFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// A keyboard has started a recording of its own. False while another one is live.
    public func register(_ id: String, styleID: String?, now: Date = Date()) -> Bool {
        (try? change { state in
            guard state?.isLive != true else { return false }
            var next = ContinuousDictation(id: id, phase: .recording, changedAt: now, seenAt: now, styleID: styleID)
            next.byKeyboard = true
            state = next
            return true
        }) ?? false
    }

    /// Finish. False when it had already ended.
    public func finish(_ id: String, styleID: String? = nil, now: Date = Date()) -> Bool {
        ask(id, .finishing, now) { if let styleID { $0.styleID = styleID } }
    }

    public func cancel(_ id: String, now: Date = Date()) -> Bool { ask(id, .cancelling, now) }

    /// The style picked in one keyboard also counts in the next. Nil goes back to the default.
    public func setStyle(_ styleID: String?, for id: String) {
        _ = try? change { state in if state?.id == id, state?.phase == .recording { state?.styleID = styleID } }
    }

    private func ask(_ id: String, _ phase: ContinuousDictation.Phase, _ now: Date,
                     _ also: (inout ContinuousDictation) -> Void = { _ in }) -> Bool {
        (try? change { state in
            guard var next = state, next.id == id,
                  next.phase == .recording || (next.phase == .finishing && phase == .cancelling) else { return false }
            next.phase = phase
            next.changedAt = now
            also(&next)
            state = next
            return true
        }) ?? false
    }

    /// Gives a finished recording to one caller, once. Whoever gets it types the words.
    public func claim(_ id: String) -> ContinuousDictation? {
        (try? change { state in
            guard let ready = state, ready.id == id, ready.phase == .ready else { return nil }
            state = nil
            return ready
        })
    }

    /// How the last dictation ended, told once. Also a finished one whose keyboard went away: its words are
    /// offered, never typed.
    public func takeNews(now: Date = Date()) -> ContinuousDictation? {
        (try? change { state in
            guard let news = state else { return nil }
            let age = now.timeIntervalSince(news.changedAt)
            guard news.phase == .ended || (news.phase == .ready && age > ContinuousDictation.handoverTime) else { return nil }
            state = nil
            return age <= ContinuousDictation.newsLifetime ? news : nil
        })
    }

    // MARK: - Recorder

    /// The request to act on, once. A link alone never opens the microphone: another app can open links too.
    public func takeRequest(now: Date = Date()) -> ContinuousDictation? {
        (try? change { state in
            guard let request = state, request.phase == .requested else { return nil }
            state = nil
            let age = now.timeIntervalSince(request.changedAt)
            return age >= -1 && age <= ContinuousDictation.requestLifetime ? request : nil
        })
    }

    /// The microphone is on. Throws when a keyboard's own recording has become the live one meanwhile.
    public func begin(_ request: ContinuousDictation, now: Date = Date()) throws {
        try change { state in
            guard state?.isLive != true else { throw StoreError.busy }
            var next = request
            next.phase = .recording
            next.changedAt = now
            next.seenAt = now
            state = next
        }
    }

    /// Reports the sound level and returns what a keyboard asked for. Nil when this recording is no longer
    /// the shared one, so the app must stop.
    public func report(_ id: String, level: Float, seconds: Double, now: Date = Date()) throws -> ContinuousDictation.Phase? {
        try change { state in
            guard var next = state, next.id == id, next.isLive else { return nil }
            next.level = level
            next.seconds = seconds
            next.seenAt = now
            state = next
            return next.phase
        }
    }

    /// The request could not be carried out. The microphone never opened.
    public func refuse(_ request: ContinuousDictation, now: Date = Date()) {
        _ = try? change { state in
            guard state == nil else { return }
            var next = request
            next.phase = .ended
            next.ending = .notStarted
            next.changedAt = now
            state = next
        }
    }

    /// The microphone is off and the audio is as safe as it gets. `ending` nil means it was finished as asked.
    /// True when it was cancelled in the last moment. Then nobody hears about it, and the caller must
    /// `dropContinuousDictation`, so that nothing sends it.
    @discardableResult
    public func end(_ id: String, _ ending: ContinuousDictation.Ending?, saved: Bool, complete: Bool = true,
                    seconds: Double = 0, now: Date = Date()) -> Bool {
        (try? change { state in
            guard var next = state, next.id == id, next.isLive else { return false }
            if next.phase == .cancelling {
                state = nil
                return true
            }
            // A call or the limit can come just after Finish was tapped. The words still go to who asked.
            let asked = next.phase == .finishing && (ending == nil || ending == .interrupted || ending == .limit)
            next.phase = asked && saved ? .ready : .ended
            next.ending = next.phase == .ready ? nil : ending ?? .stopped
            next.changedAt = now
            next.level = 0
            next.seconds = seconds
            note(&next, now: now, ending: next.ending)
            next.isSaved = saved
            next.isComplete = complete
            state = next
            return false
        }) ?? false
    }

    /// Cancelled as asked, so there is nothing to tell.
    public func drop(_ id: String) {
        _ = try? change { state in if state?.id == id { state = nil } }
    }

    // MARK: - File

    private func change<Result>(_ body: (inout ContinuousDictation?) throws -> Result) throws -> Result {
        let descriptor = open(lockFile.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw StoreError.locked }
        defer { close(descriptor) }
        // Each change takes well under a millisecond. Waiting longer means something is wrong.
        var tries = 0
        while flock(descriptor, LOCK_EX | LOCK_NB) != 0 {
            tries += 1
            guard tries < 100 else { throw StoreError.locked }
            usleep(2_000)
        }
        defer { flock(descriptor, LOCK_UN) }
        let before = current
        var state = before
        let result = try body(&state)
        guard state != before else { return result }
        if let state {
            try JSONEncoder().encode(state).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else {
            try FileManager.default.removeItem(at: file)
        }
        return result
    }
}

extension DictationCoordinator {
    /// Puts the audio of a continuous dictation in Today before anybody transcribes it, so closing the app,
    /// losing the network or losing the keyboard cannot lose it. False when there is too little to be speech,
    /// and then the file is left alone.
    public func keepContinuousDictation(_ id: String, styleID: String? = nil,
                                        code: String = "interrupted",
                                        message: String = "The recording was saved before it became text. Retry to transcribe it.") throws -> Bool {
        if database.historyItem(id: id) != nil { return true }
        return try saveForRetry(requestID: id, audioURL: continuousRecording(id), source: .iPhoneKeyboard,
                                code: code, message: message, styleID: styleID) != nil
    }

    public func continuousRecording(_ id: String) -> URL {
        database.recordingsDirectory.appendingPathComponent("\(id).wav")
    }

    /// Cancelled by the person, by the rule for every dictation on the iPhone.
    public func dropContinuousDictation(_ id: String, seconds: Double, styleID: String?) {
        _ = cancelRecording(requestID: id, audioURL: continuousRecording(id), seconds: seconds, source: .iPhoneKeyboard, styleID: styleID)
    }

    /// Asks a keyboard that records to stop. It is saved in Today and nothing is typed. Nil when none was recording.
    /// `isOurs` is false when a keyboard had already asked for the end: then that keyboard sends it.
    public func stopContinuousDictation(in store: ContinuousDictationStore) -> (id: String, isOurs: Bool)? {
        rescueContinuousDictation(in: store)
        guard let running = store.current, running.isLive else { return nil }
        if store.finish(running.id) { return (running.id, true) }
        // The shared file can be busy for a moment. Without a second try the microphone would stay on.
        let stillRecords = store.current.map { $0.id == running.id && $0.phase == .recording } ?? false
        return (running.id, stillRecords && store.finish(running.id))
    }

    /// Saves a recording whose recorder was closed or stopped by iOS. `appStarted` is for the app itself: it records
    /// nothing yet, so its own live recording can only be from before it was closed. True when there was one.
    @discardableResult
    public func rescueContinuousDictation(in store: ContinuousDictationStore, appStarted: Bool = false,
                                          now: Date = Date()) -> Bool {
        guard let lost = store.current, lost.isLive,
              (appStarted && !lost.byKeyboard) || lost.isAbandoned(at: now) else { return false }
        if lost.phase == .cancelling {
            dropContinuousDictation(lost.id, seconds: lost.seconds, styleID: lost.styleID)
            store.drop(lost.id)
            return true
        }
        // Saved first: if this is cut off too, the next one to look does it again.
        var saved = false
        var ending = lost.byKeyboard ? ContinuousDictation.Ending.iPhoneStopped : .appClosed
        do { saved = try keepContinuousDictation(lost.id, styleID: lost.styleID) } catch { ending = .notSaved }
        store.end(lost.id, ending, saved: saved, seconds: lost.seconds, now: now)
        return true
    }
}

/// How the Dictate control reaches the app. The control is compiled into the widget too, which cannot see the app's code.
@MainActor
public enum DictateControl {
    /// The system shows this text beside the control.
    public struct Refusal: LocalizedError, CustomLocalizedStringResourceConvertible {
        private let reason: String
        public var errorDescription: String? { reason }
        public var localizedStringResource: LocalizedStringResource { "\(reason)" }
        public init(_ reason: String) { self.reason = reason }
    }

    /// Starts a dictation in the background, or stops and saves the one that is running.
    public static var press: (@MainActor () async throws -> Void)?
}
