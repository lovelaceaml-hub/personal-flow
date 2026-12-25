import Foundation
import Observation

/// What was heard so far in a meeting that is still being recorded. Times are places in the recording, in seconds.
public struct MeetingLiveWords: Equatable, Sendable {
    public struct Line: Equatable, Sendable, Identifiable {
        public enum Content: Equatable, Sendable {
            case words(String)
            /// There was no connection. `until` is nil while there is still none.
            case missing(until: TimeInterval?)
        }

        public let id: Int
        public internal(set) var start: TimeInterval
        public internal(set) var content: Content
    }

    public private(set) var lines: [Line] = []
    /// The sentence being spoken. It still changes.
    public private(set) var current = ""
    private var currentStart: TimeInterval = 0
    /// Everything before this was heard, or is marked as missing. The last moment before a pause is neither,
    /// because its answer is not waited for. The final transcript has it.
    private(set) var heardUntil: TimeInterval = 0

    /// A pause this long, or this much text, starts a new line.
    private static let pause = 2.0, longestLine = 30.0
    /// Shorter gaps are not worth a line.
    private static let shortestGap = 1.0

    /// `offset` is where in the recording the connection began.
    mutating func hear(_ piece: HeardPiece, offset: TimeInterval) {
        closeGap(at: offset)
        let start = offset + piece.start
        guard piece.isFinal else { return (current, currentStart) = (piece.text, start) }
        current = ""
        if !piece.text.isEmpty { add(piece.text, from: start) }
        heardUntil = max(heardUntil, offset + piece.end)
    }

    private mutating func add(_ text: String, from start: TimeInterval) {
        if let last = lines.last, case .words(let words) = last.content, start - heardUntil < Self.pause, start - last.start < Self.longestLine {
            lines[lines.count - 1].content = .words(words + " " + text)
        } else {
            lines.append(Line(id: lines.count, start: start, content: .words(text)))
        }
    }

    /// The connection ends, by itself or because the recording paused. What was being said stays as it is.
    mutating func settle() {
        if !current.isEmpty { add(current, from: max(heardUntil, currentStart)) }
        current = ""
    }

    /// The connection that began at `offset` was lost.
    mutating func lose(offset: TimeInterval) {
        settle()
        heardUntil = max(heardUntil, offset)
        if case .missing(until: nil) = lines.last?.content { return }
        lines.append(Line(id: lines.count, start: heardUntil, content: .missing(until: nil)))
    }

    private mutating func closeGap(at end: TimeInterval) {
        guard let gap = lines.last, case .missing(until: nil) = gap.content else { return }
        if end - gap.start < Self.shortestGap { lines.removeLast() } else { lines[lines.count - 1].content = .missing(until: end) }
        heardUntil = max(heardUntil, end)
    }
}

/// The transcript on screen while a meeting is being recorded. It is a preview in the memory of the app: it goes
/// into no file, log, sync or search, and the transcript that is saved comes from the recording.
///
/// It must never cost the recording anything. When the connection is gone the gap is marked and nothing piles up.
@MainActor
@Observable
public final class MeetingLiveTranscript {
    /// Off until the person turns it on. Other people's voices do not follow from the switch for one's own dictation.
    public static let enabledSetting = "meeting.live_transcript"
    /// A meeting somebody forgot to stop costs no more than this many hours.
    public static let maxHours = 3

    public enum Status: Equatable, Sendable {
        /// Sound goes out, and nothing came back yet.
        case connecting
        case listening, paused, noConnection
        /// A wrong key or no credit. It is not tried again in this meeting.
        case refused
        /// `maxHours` were sent.
        case ended
        /// The person ended it, for example because somebody in the meeting objects.
        case stopped
    }

    enum Event: Sendable {
        case piece(HeardPiece)
        case stopped(CloudError)
    }

    typealias Connect = @Sendable (_ report: @escaping @Sendable (Event) -> Void) -> any RealtimeTranscriptionStreamer

    public private(set) var words = MeetingLiveWords()
    public private(set) var status = Status.paused
    @ObservationIgnored private let connect: Connect
    @ObservationIgnored private let sleep: @Sendable (TimeInterval) async throws -> Void
    @ObservationIgnored private let feed: Feed
    @ObservationIgnored private var listener: Task<Void, Never>?
    @ObservationIgnored private var nextTry: Task<Void, Never>?
    @ObservationIgnored private var failures = 0

    init(maxSeconds: TimeInterval = Double(maxHours) * 3_600, connect: @escaping Connect,
         sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.connect = connect
        self.sleep = sleep
        feed = Feed(maxSeconds: maxSeconds)
    }

    /// Sound of the recording, 16 kHz mono PCM16, from any thread.
    public nonisolated func hear(_ sound: Data) { feed.hear(sound) }

    /// The recording starts or goes on after a pause. `elapsed` is how long it is by now.
    public func begin(at elapsed: TimeInterval) {
        feed.move(to: elapsed)
        guard status == .paused else { return }
        if feed.isUsedUp { return end(.ended) }
        failures = 0
        open()
    }

    /// The recording paused or ended. Nothing more is sent.
    public func pause() {
        close()
        words.settle()
        switch status {
        case .connecting, .listening, .noConnection: status = .paused
        case .paused, .refused, .ended, .stopped: break
        }
    }

    /// Nothing more is sent in this meeting. The recording goes on.
    public func stop() { end(.stopped) }

    private func open() {
        status = .connecting
        let (events, report) = AsyncStream.makeStream(of: Event.self)
        let offset = feed.connect(connect { report.yield($0) })
        listener = Task { [weak self] in
            for await event in events {
                guard let self, !Task.isCancelled else { return }
                self.handle(event, offset: offset)
            }
        }
    }

    private func close() {
        nextTry?.cancel()
        nextTry = nil
        listener?.cancel()
        listener = nil
        feed.disconnect()
    }

    private func handle(_ event: Event, offset: TimeInterval) {
        switch event {
        case .piece(let piece):
            words.hear(piece, offset: offset)
            failures = 0
            status = .listening
            if feed.isUsedUp { end(.ended) }
        case .stopped(let error):
            if feed.isUsedUp { return end(.ended) }
            words.lose(offset: offset)
            guard error.retryable else { return end(.refused) }
            close()
            status = .noConnection
            let wait = min(30, pow(2, Double(failures)))
            failures += 1
            nextTry = Task { [weak self, sleep] in
                do { try await sleep(wait) } catch { return }
                guard !Task.isCancelled else { return }
                self?.open()
            }
        }
    }

    private func end(_ last: Status) {
        close()
        words.settle()
        status = last
    }

    /// Hands sound to the connection of the moment and counts where in the recording it is.
    private final class Feed: @unchecked Sendable {
        private static let bytesPerSecond = 32_000.0
        private let lock = NSLock()
        private let maxSeconds: TimeInterval
        private var position: TimeInterval = 0
        private var sent: TimeInterval = 0
        private var streamer: (any RealtimeTranscriptionStreamer)?

        init(maxSeconds: TimeInterval) { self.maxSeconds = maxSeconds }

        var isUsedUp: Bool { lock.withLock { sent >= maxSeconds } }

        func move(to seconds: TimeInterval) { lock.withLock { position = seconds } }

        func hear(_ sound: Data) {
            let seconds = Double(sound.count) / Self.bytesPerSecond
            lock.withLock {
                position += seconds
                guard let streamer, sent < maxSeconds else { return }
                sent += seconds
                streamer.enqueuePCM16_16kHz(sound)
            }
        }

        func connect(_ next: any RealtimeTranscriptionStreamer) -> TimeInterval {
            lock.withLock {
                streamer = next
                return position
            }
        }

        func disconnect() {
            lock.withLock {
                defer { streamer = nil }
                return streamer
            }?.cancel()
        }
    }

    #if DEBUG
    /// Made-up words for screenshots. It has no connection and never opens one.
    public static func sample() -> MeetingLiveTranscript {
        let live = MeetingLiveTranscript(connect: { _ in NoStreamer() })
        for (text, start, end) in [("We looked at three quotes for the shed.", 2.0, 6.0),
                                   ("Robin will order the cedar one by Friday.", 9.0, 14.0)] {
            live.words.hear(HeardPiece(text: text, start: start, end: end, isFinal: true), offset: 0)
        }
        live.words.lose(offset: 0)
        live.words.hear(HeardPiece(text: "Then we agreed to paint the porch sage green.", start: 1, end: 5, isFinal: true), offset: 96)
        live.words.hear(HeardPiece(text: "Alex brings the paint", start: 6, end: 8, isFinal: false), offset: 96)
        live.status = .listening
        return live
    }

    private final class NoStreamer: RealtimeTranscriptionStreamer {
        func start() async {}
        nonisolated func enqueuePCM16_16kHz(_ data: Data) {}
        func finish(timeoutSeconds: TimeInterval) async throws -> TranscriptionResult { throw CancellationError() }
        func cancel() {}
    }
    #endif
}

public extension DictationCoordinator {
    /// The live words of one meeting, or nil while their switch is off or there is no Deepgram key. This is the only
    /// place that opens such a connection, so nothing is sent without the switch. No word of the dictionary goes along.
    @MainActor
    func meetingLiveTranscript() -> MeetingLiveTranscript? {
        guard database.getSettingBool(MeetingLiveTranscript.enabledSetting, default: false) else { return nil }
        let config = vault.loadConfig()
        guard config.hasDeepgramKey else { return nil }
        let key = config.deepgramKey, factory = liveFactory
        return MeetingLiveTranscript(connect: { report in
            let streamer = DeepgramRealtimeStreamer(
                apiKey: key, unsentLimit: 10,
                meeting: .init(onPiece: { report(.piece($0)) }, onStop: { report(.stopped($0)) }),
                factory: factory
            )
            Task { await streamer.start() }
            return streamer
        })
    }
}
