import Foundation
import os
import Testing
@testable import PersonalFlowContracts

/// The live words of a meeting. Everything here is made up: no sound, no key and no service.
@MainActor
struct MeetingLiveTranscriptTests {
    /// Stands for the live service. It takes sound and says what the test tells it to.
    private final class Line: RealtimeTranscriptionStreamer, @unchecked Sendable {
        let report: @Sendable (MeetingLiveTranscript.Event) -> Void
        private let state = OSAllocatedUnfairLock(initialState: (bytes: 0, isCancelled: false))
        init(_ report: @escaping @Sendable (MeetingLiveTranscript.Event) -> Void) { self.report = report }
        var bytes: Int { state.withLock { $0.bytes } }
        var isCancelled: Bool { state.withLock { $0.isCancelled } }
        func start() async {}
        nonisolated func enqueuePCM16_16kHz(_ data: Data) { state.withLock { $0.bytes += data.count } }
        func finish(timeoutSeconds: TimeInterval) async throws -> TranscriptionResult { throw CancellationError() }
        func cancel() { state.withLock { $0.isCancelled = true } }
        func say(_ text: String, _ start: Double, _ end: Double, final: Bool = true) {
            report(.piece(HeardPiece(text: text, start: start, end: end, isFinal: final)))
        }
        func drop(retryable: Bool = true) {
            report(.stopped(CloudError(code: "network_unreachable", message: "Gone", retryable: retryable)))
        }
    }

    private final class Service: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: (lines: [Line](), waits: [TimeInterval]()))
        var lines: [Line] { state.withLock { $0.lines } }
        var waits: [TimeInterval] { state.withLock { $0.waits } }
        func add(_ line: Line) { state.withLock { $0.lines.append(line) } }

        @MainActor func transcript(maxSeconds: TimeInterval = 10_800) -> MeetingLiveTranscript {
            MeetingLiveTranscript(maxSeconds: maxSeconds, connect: { report in
                let line = Line(report)
                self.add(line)
                return line
            }, sleep: { seconds in
                self.state.withLock { $0.waits.append(seconds) }
                try Task.checkCancellation()
            })
        }
    }

    private static let second = Data(count: 32_000)

    private func until(_ what: () -> Bool) async throws {
        for _ in 0..<2_000 where !what() { try await Task.sleep(for: .milliseconds(1)) }
        try #require(what())
    }

    private func speak(_ live: MeetingLiveTranscript, seconds: Int) { for _ in 0..<seconds { live.hear(Self.second) } }

    @Test func aLostConnectionLeavesAGapAndTheNextOneGoesOnAtTheRightTime() async throws {
        let service = Service(), live = service.transcript()
        live.begin(at: 0)
        speak(live, seconds: 10)
        service.lines[0].say("The shed is cedar.", 1, 4)
        service.lines[0].say("Robin", 5, 6, final: false)
        try await until { live.words.current == "Robin" }
        service.lines[0].drop()
        try await until { service.lines.count == 2 }
        #expect(live.status == .connecting && service.lines[0].isCancelled)
        #expect(live.words.current.isEmpty && live.words.lines.map(\.content) == [.words("The shed is cedar. Robin"), .missing(until: nil)])
        #expect(service.lines[1].bytes == 0, "The missed sound is not sent later")
        speak(live, seconds: 5)
        service.lines[1].say("Alex brings paint.", 2, 4)
        try await until { live.status == .listening }
        #expect(live.words.lines.map(\.content) == [.words("The shed is cedar. Robin"), .missing(until: 10), .words("Alex brings paint.")])
        #expect(live.words.lines.map(\.start) == [1, 4, 12])
    }

    @Test func triesGrowSlowerUntilSomethingIsHeardAgain() async throws {
        let service = Service(), live = service.transcript()
        live.begin(at: 0)
        for count in 1...7 {
            service.lines[count - 1].drop()
            try await until { service.lines.count == count + 1 }
        }
        #expect(service.waits == [1, 2, 4, 8, 16, 30, 30])
        #expect(live.words.lines.count == 1, "One gap, however many tries")
        service.lines[7].say("", 0, 1)
        try await until { live.status == .listening }
        service.lines[7].drop()
        try await until { service.lines.count == 9 }
        #expect(service.waits.last == 1)
    }

    @Test func aRefusalIsNotTriedAgainInThisMeeting() async throws {
        let service = Service(), live = service.transcript()
        live.begin(at: 0)
        service.lines[0].drop(retryable: false)
        try await until { live.status == .refused }
        live.pause()
        live.begin(at: 40)
        speak(live, seconds: 3)
        #expect(live.status == .refused && service.lines.count == 1 && service.lines[0].bytes == 0)
    }

    @Test func aPauseClosesTheConnectionAndTimesGoOnAfterIt() async throws {
        let service = Service(), live = service.transcript()
        speak(live, seconds: 2)
        #expect(service.lines.isEmpty, "Nothing is sent before the recording begins")
        live.begin(at: 0)
        speak(live, seconds: 60)
        service.lines[0].say("Before the call", 57, 59, final: false)
        try await until { !live.words.current.isEmpty }
        live.pause()
        speak(live, seconds: 5)
        #expect(live.status == .paused && service.lines[0].isCancelled && service.lines[0].bytes == 60 * 32_000)
        live.begin(at: 60)
        service.lines[1].say("After the call.", 3, 5)
        service.lines[0].say("Too late", 59, 60)
        try await until { live.words.lines.count == 2 }
        #expect(live.words.lines.map(\.content) == [.words("Before the call"), .words("After the call.")])
        #expect(live.words.lines.map(\.start) == [57, 63])
    }

    @Test func aPauseWithoutAConnectionStopsTrying() async throws {
        let service = Service()
        let live = MeetingLiveTranscript(connect: { report in
            let line = Line(report)
            service.add(line)
            return line
        })
        live.begin(at: 0)
        service.lines[0].drop()
        try await until { live.status == .noConnection }
        live.pause()
        try await Task.sleep(for: .milliseconds(1_200))
        #expect(service.lines.count == 1 && live.status == .paused)
    }

    @Test func aForgottenMeetingStopsSending() async throws {
        let service = Service(), live = service.transcript(maxSeconds: 20)
        live.begin(at: 0)
        speak(live, seconds: 50)
        #expect(service.lines[0].bytes == 20 * 32_000)
        service.lines[0].say("Still here.", 18, 20)
        try await until { live.status == .ended }
        live.pause()
        live.begin(at: 50)
        speak(live, seconds: 5)
        #expect(live.status == .ended && service.lines.count == 1)
        #expect(live.words.lines.map(\.content) == [.words("Still here.")])
    }

    @Test func theLimitHoldsAfterAPauseToo() {
        let service = Service(), live = service.transcript(maxSeconds: 20)
        live.begin(at: 0)
        speak(live, seconds: 50)
        live.pause()
        live.begin(at: 50)
        #expect(live.status == .ended && service.lines.count == 1)
    }

    @Test func whoStopsItSendsNothingMoreInThisMeeting() async throws {
        let service = Service(), live = service.transcript()
        live.begin(at: 0)
        speak(live, seconds: 5)
        service.lines[0].say("The shed is cedar.", 1, 4)
        try await until { live.status == .listening }
        live.stop()
        speak(live, seconds: 5)
        live.pause()
        live.begin(at: 10)
        speak(live, seconds: 5)
        #expect(live.status == .stopped && service.lines.count == 1)
        #expect(service.lines[0].isCancelled && service.lines[0].bytes == 5 * 32_000)
        #expect(live.words.lines.map(\.content) == [.words("The shed is cedar.")], "What was heard stays")
    }

    @Test func twoHoursKeepEveryWordInShortLines() {
        var words = MeetingLiveWords()
        for index in 0..<1_800 {
            let start = Double(index) * 4
            words.hear(HeardPiece(text: "word\(index)", start: start, end: start + 1, isFinal: false), offset: 0)
            words.hear(HeardPiece(text: "word\(index)", start: start, end: start + 4, isFinal: true), offset: 0)
        }
        let said = words.lines.flatMap { line -> [Substring] in
            if case .words(let text) = line.content { text.split(separator: " ") } else { [] }
        }
        #expect(said.count == 1_800 && said.first == "word0" && said.last == "word1799")
        #expect(words.lines.count == 225, "A new line about every 30 seconds")
        #expect(Set(words.lines.map(\.id)).count == words.lines.count)
    }

    @Test func aSilenceStartsANewLine() {
        var words = MeetingLiveWords()
        words.hear(HeardPiece(text: "One.", start: 0, end: 2, isFinal: true), offset: 0)
        words.hear(HeardPiece(text: "Two.", start: 2.5, end: 4, isFinal: true), offset: 0)
        words.hear(HeardPiece(text: "Three.", start: 9, end: 10, isFinal: true), offset: 0)
        #expect(words.lines.map(\.content) == [.words("One. Two."), .words("Three.")])
    }

    // MARK: The switch

    private func makeCoordinator(_ config: CloudConfig, factory: any RealtimeWebSocketFactory) throws -> (DictationCoordinator, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pf-live-\(UUID().uuidString)")
        let database = try FlowDatabase(rootDirectory: folder)
        return (DictationCoordinator(database: database, vault: KeychainVault(readOnly: config), polishLimit: { _ in 1 }, liveFactory: factory), folder)
    }

    @Test func nothingIsSentUntilTheSwitchIsOn() async throws {
        let factory = Sockets { Socket() }
        // The switch for dictation is on, and must not count for a meeting.
        let (coordinator, folder) = try makeCoordinator(CloudConfig(deepgramKey: "d", realtimeStreamingEnabled: true), factory: factory)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(coordinator.meetingLiveTranscript() == nil)
        try coordinator.database.setSettings([MeetingLiveTranscript.enabledSetting: "false"])
        #expect(coordinator.meetingLiveTranscript() == nil)
        try coordinator.database.setSettings([MeetingLiveTranscript.enabledSetting: "true"])
        let live = try #require(coordinator.meetingLiveTranscript())
        #expect(factory.requests.isEmpty, "The recording opens the connection")
        live.begin(at: 0)
        try await until { factory.requests.count == 1 }
        live.pause()
        let request = factory.requests[0]
        let items = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "mip_opt_out", value: "true")))
        #expect(!items.contains { $0.name == "keyterm" }, "No word of the dictionary goes along")
        #expect(!request.allowsConstrainedNetworkAccess, "Not in Low Data Mode")
    }

    @Test func withoutAKeyThereIsNoLiveTranscript() throws {
        let (coordinator, folder) = try makeCoordinator(CloudConfig(openAIKey: "o"), factory: Sockets { Socket() })
        defer { try? FileManager.default.removeItem(at: folder) }
        try coordinator.database.setSettings([MeetingLiveTranscript.enabledSetting: "true"])
        #expect(coordinator.meetingLiveTranscript() == nil)
    }

    // MARK: The connection

    /// A connection that says `inbox` and then waits, or fails with a status or an unanswered question.
    private final class Socket: RealtimeWebSocketConnection, @unchecked Sendable {
        private let inbox: OSAllocatedUnfairLock<[String]>
        private let closed = OSAllocatedUnfairLock(initialState: false)
        var isClosed: Bool { closed.withLock { $0 } }
        let refusedStatus: Int?
        let answers: Bool
        /// The refusal reaches the sound first, and the answer never.
        let onlySendingFails: Bool

        init(inbox: [String] = [], refusedStatus: Int? = nil, answers: Bool = true, onlySendingFails: Bool = false) {
            self.inbox = OSAllocatedUnfairLock(initialState: inbox)
            (self.refusedStatus, self.answers, self.onlySendingFails) = (refusedStatus, answers, onlySendingFails)
        }

        func sendText(_ text: String) async throws {}
        func sendData(_ data: Data) async throws { if refusedStatus != nil { throw URLError(.networkConnectionLost) } }
        func ping() async throws { if !answers { try await Task.sleep(for: .seconds(60)) } }
        func close() { closed.withLock { $0 = true } }

        func receiveText() async throws -> String {
            if refusedStatus != nil, !onlySendingFails { throw URLError(.badServerResponse) }
            while !closed.withLock({ $0 }) {
                if let next = inbox.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { return next }
                try await Task.sleep(for: .milliseconds(5))
            }
            throw URLError(.cancelled)
        }
    }

    private final class Sockets: RealtimeWebSocketFactory {
        private let make: @Sendable () -> Socket
        private let asked = OSAllocatedUnfairLock(initialState: [URLRequest]())
        init(_ make: @escaping @Sendable () -> Socket) { self.make = make }
        var requests: [URLRequest] { asked.withLock { $0 } }
        func connect(request: URLRequest) -> any RealtimeWebSocketConnection {
            asked.withLock { $0.append(request) }
            return make()
        }
    }

    private func stream(_ socket: Socket, ping: TimeInterval = 10, answer: TimeInterval = 10,
                        lowDataMode: @escaping @Sendable () async -> Void = { try? await Task.sleep(for: .seconds(600)) }) async -> (DeepgramRealtimeStreamer, OSAllocatedUnfairLock<([HeardPiece], [CloudError])>) {
        let heard = OSAllocatedUnfairLock(initialState: ([HeardPiece](), [CloudError]()))
        let streamer = DeepgramRealtimeStreamer(
            apiKey: "test-key",
            meeting: .init(onPiece: { piece in heard.withLock { $0.0.append(piece) } }, onStop: { error in heard.withLock { $0.1.append(error) } }, pingSeconds: ping, answerSeconds: answer, lowDataMode: lowDataMode),
            factory: Sockets { socket }
        )
        await streamer.start()
        return (streamer, heard)
    }

    @Test func everyPieceComesWithItsPlace() async throws {
        let (streamer, heard) = await stream(Socket(inbox: [
            #"{"type":"Results","is_final":false,"start":1.5,"duration":1.0,"channel":{"alternatives":[{"transcript":"the shed"}]}}"#,
            #"{"type":"Results","is_final":true,"start":1.5,"duration":2.5,"channel":{"alternatives":[{"transcript":"The shed is cedar."}]}}"#,
            #"{"type":"Results","is_final":true,"start":4.0,"duration":3.0,"channel":{"alternatives":[{"transcript":""}]}}"#
        ]))
        try await until { heard.withLock { $0.0.count } == 3 }
        #expect(heard.withLock { $0.0 } == [
            HeardPiece(text: "the shed", start: 1.5, end: 2.5, isFinal: false),
            HeardPiece(text: "The shed is cedar.", start: 1.5, end: 4, isFinal: true),
            HeardPiece(text: "", start: 4, end: 7, isFinal: true)
        ])
        streamer.cancel()
        try await Task.sleep(for: .milliseconds(50))
        #expect(heard.withLock { $0.1.isEmpty }, "Closing it on purpose is no failure")
    }

    @Test func aWrongKeyIsARefusalAndALostNetworkIsNot() async throws {
        for (status, retryable) in [(401, false), (402, false), (403, false), (400, false), (429, true), (503, true)] {
            let (streamer, heard) = await stream(Socket(refusedStatus: status))
            try await until { heard.withLock { !$0.1.isEmpty } }
            #expect(heard.withLock { $0.1.map(\.retryable) } == [retryable], "\(status)")
            streamer.cancel()
        }
    }

    @Test func aRefusalThatStopsTheSoundFirstIsStillARefusal() async throws {
        let (streamer, heard) = await stream(Socket(refusedStatus: 401, onlySendingFails: true))
        streamer.enqueuePCM16_16kHz(Self.second)
        try await until { heard.withLock { !$0.1.isEmpty } }
        #expect(heard.withLock { $0.1.map(\.retryable) } == [false])
        streamer.cancel()
    }

    @Test func aConnectionThatDoesNotAnswerIsGivenUp() async throws {
        let (streamer, heard) = await stream(Socket(answers: false), ping: 0.05, answer: 0.1)
        try await until { heard.withLock { !$0.1.isEmpty } }
        #expect(heard.withLock { $0.1.map(\.retryable) } == [true])
        streamer.cancel()
    }

    @Test func lowDataModeEndsAnOpenConnection() async throws {
        let socket = Socket(), isOn = OSAllocatedUnfairLock(initialState: false)
        let (streamer, heard) = await stream(socket, lowDataMode: {
            while !isOn.withLock({ $0 }), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
        })
        try await Task.sleep(for: .milliseconds(50))
        #expect(heard.withLock { $0.1.isEmpty } && !socket.isClosed)
        isOn.withLock { $0 = true }
        try await until { heard.withLock { !$0.1.isEmpty } }
        #expect(heard.withLock { $0.1.map(\.retryable) } == [true], "It is tried again, for when the mode is off")
        try await until { socket.isClosed }
        streamer.cancel()
    }

    @Test func aConnectionThatAnswersStays() async throws {
        let (streamer, heard) = await stream(Socket(), ping: 0.05)
        try await Task.sleep(for: .milliseconds(500))
        #expect(heard.withLock { $0.1.isEmpty })
        streamer.cancel()
    }
}
