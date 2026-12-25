import Foundation
import os
import Testing
@testable import PersonalFlowContracts

/// Made-up sound: every word is a hum of a few tones, or a hiss for a whisper. A distant one rings on
/// in the room, a close one stops at once.
fileprivate struct Scene {
    enum Voice { case close, distant, whisper, distantHiss }

    private(set) var words: [HeardWord] = []
    private var samples: [Double] = []
    private var random = SeededRandom(state: 7)
    private let noise: Double

    init(noise: Double = -70, playing: Double? = nil) {
        self.noise = noise
        self.playing = playing
        pause(0.5)
    }

    /// Complete silence from the device, before the microphone delivers.
    var silentStart = 0.0

    /// In dB: something plays on in the pauses, but no word of it was heard.
    var playing: Double?
    /// It is noise without a pitch, such as traffic.
    var playsNoise = false

    mutating func pause(_ seconds: Double) {
        let size = playing.map { pow(10, $0 / 20) } ?? 0
        for index in 0..<Int(seconds * 16_000) {
            samples.append(size * (playsNoise ? random.next() * 1.7 : sin(2 * .pi * 260 * Double(index) / 16_000) * 1.4))
        }
    }

    /// `level` in dB. Words are 300 ms long with 100 ms between them. `knock` is the level of a short knock in each.
    mutating func say(_ text: String, _ level: Double, _ voice: Voice = .close, knock: Double? = nil) {
        for word in text.split(separator: " ") {
            let start = samples.count
            words.append(HeardWord(text: String(word), start: Double(start) / 16_000, end: Double(start) / 16_000 + 0.3))
            let size = pow(10, level / 20), hisses = voice == .whisper || voice == .distantHiss
            let rings = voice == .distant || voice == .distantHiss ? 0.06 : 0.004
            for index in 0..<6_400 {
                let time = Double(index) / 16_000
                let hum = [130.0, 260, 390, 520].reduce(0) { $0 + sin(2 * .pi * $1 * time) } * 0.7
                let fades = index < 4_800 ? 1 : exp(-(time - 0.3) / rings)
                var sample = size * fades * (hisses ? random.next() * 1.7 : hum)
                if let knock, (1_600..<2_880).contains(index) { sample += pow(10, knock / 20) * random.next() * 1.7 }
                samples.append(sample)
            }
        }
    }

    func pcm() -> Data {
        var random = SeededRandom(state: 11)
        let size = pow(10, noise / 20) * 1.7
        return samples.enumerated().reduce(into: Data()) { data, item in
            let sound = Double(item.offset) < silentStart * 16_000 ? 0 : item.element + random.next() * size
            let value = Int16(max(-1, min(1, sound)) * 32_767)
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
    }

    /// The words that are used. `moving` gives one word a wrong place, as the service sometimes does.
    func kept(chunk: Int = 3_200, moving: Int? = nil, by seconds: Double = 0) -> String {
        var words = words
        if let moving { words[moving].start += seconds; words[moving].end += seconds }
        var near = NearVoice()
        let pcm = pcm()
        for start in stride(from: 0, to: pcm.count, by: chunk) { near.add(pcm[start..<min(start + chunk, pcm.count)]) }
        return zip(words, near.keeps(words)).filter(\.1).map(\.0.text).joined(separator: " ")
    }
}

fileprivate struct SeededRandom {
    var state: UInt64
    /// -1 to 1.
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 33) / Double(1 << 30) - 1
    }
}

@Suite("Words of a distant voice are left out")
struct NearVoiceTests {
    @Test("a video in the pauses goes, the person's words stay")
    func videoInPauses() {
        var scene = Scene(playing: -54)
        scene.say("please water the plants", -35)
        scene.pause(0.6)
        scene.say("welcome back to the show", -52, .distant)
        scene.pause(0.6)
        scene.say("use the green can", -35)
        scene.say("today we visit an island", -53, .distant)
        #expect(scene.kept() == "please water the plants use the green can")
        #expect(scene.kept(chunk: 1_366) == "please water the plants use the green can", "The size of the pieces does not matter")
    }

    @Test("the first word of a sentence stays when the service places it too early, over the video")
    func earlyWord() {
        var scene = Scene(playing: -54)
        scene.say("please water the plants before you leave", -35)
        scene.pause(1)
        scene.say("welcome back to the show today we visit an island", -52, .distant)
        scene.say("use the green can", -35)
        for (word, name) in [(0, "please"), (17, "use")] {
            #expect(scene.kept(moving: word, by: -0.45) == "please water the plants before you leave use the green can", "\(name)")
        }
    }

    @Test("a video that plays before the person speaks goes too")
    func videoFirst() {
        var scene = Scene(playing: -54)
        scene.say("welcome back to the show", -52, .distant)
        scene.pause(0.5)
        scene.say("today we visit an island", -52, .distant)
        scene.say("please water the plants", -35)
        #expect(scene.kept() == "please water the plants")
        // Without any pause it could be just a soft sentence, so it stays.
        var other = Scene()
        other.say("welcome back to the show today we visit an island far out in the sea and look for birds that nest there", -52, .distant)
        other.say("please water the plants", -35)
        #expect(!other.words.isEmpty && other.kept() == other.words.map(\.text).joined(separator: " "))
    }

    @Test("a video that talks without a rest goes once it has filled two pauses of the person")
    func videoWithoutRests() {
        let video = "welcome back to the show today we visit an island far out in the sea"
        for (pauses, rest) in [(1, 0.0), (2, 0), (2, 0.9)] {
            var scene = Scene()
            scene.say("please water the plants", -35)
            for _ in 0..<pauses {
                scene.pause(rest)
                scene.say(video, -52, .distant)
                scene.pause(rest)
                scene.say("use the green can", -35)
            }
            let goes = pauses == 2 && rest == 0
            #expect(scene.kept() == "please water the plants" + String(repeating: (goes ? "" : " " + video) + " use the green can", count: pauses),
                    "\(pauses) pauses, \(rest) s of quiet around it, as beside somebody who answers")
        }
    }

    @Test("two short answers, or longer ones over traffic, are not a video that talks without a rest")
    func softAnswers() {
        for (answer, traffic) in [("yes I will today", nil), ("yes I will do that today and then call you from the station", -54.0)] {
            var scene = Scene(playing: traffic)
            scene.playsNoise = true
            scene.say("please water the plants", -35)
            for _ in 0..<2 {
                scene.pause(traffic == nil ? 0 : 0.7)
                scene.say(answer, -52, .distant)
                scene.pause(traffic == nil ? 0 : 0.7)
                scene.say("use the green can", -35)
            }
            #expect(scene.kept() == scene.words.map(\.text).joined(separator: " "), "\(answer)")
        }
    }

    @Test("a video 20 dB softer goes, also when it is only a little louder than the room")
    func videoNearNoise() {
        var scene = Scene(noise: -62, playing: -55)
        scene.say("please water the plants", -35)
        scene.pause(0.6)
        scene.say("welcome back to the show", -55, .distant)
        #expect(scene.kept() == "please water the plants")
    }

    @Test("every doubt keeps all words", arguments: [
        ("one voice", -36.0, Scene.Voice.close, -70.0),
        ("a second person close by", -41, .close, -70),
        ("a voice that trails off", -46, .close, -70),
        ("a much softer voice close by", -52, .close, -70),
        ("a voice 22 dB softer close by, such as after leaning in", -57, .close, -80),
        ("a soft voice close by, half hidden by noise", -50, .close, -58),
        ("a video nearly as loud", -45, .distant, -70),
        ("a whisper", -52, .whisper, -70),
        ("a whisper that rings on in the room", -52, .distantHiss, -70)
    ])
    fileprivate func doubtsKeep(_ name: String, level: Double, voice: Scene.Voice, noise: Double) {
        for silence in [0, 0.4] {
            var scene = Scene(noise: noise, playing: level - 2)
            scene.silentStart = silence
            scene.say("please water the plants", -35)
            scene.pause(0.6)
            scene.say("use the small green can", level, voice)
            #expect(scene.kept() == "please water the plants use the small green can", "\(name)")
            var other = Scene(noise: noise, playing: level - 2)
            other.silentStart = silence
            other.say("use the small green can", level, voice)
            other.pause(0.6)
            other.say("please water the plants", -35)
            #expect(other.kept() == "use the small green can please water the plants", "\(name), first")
        }
    }

    @Test("one to three soft words beside the person's own words stay, also with a video in the pauses")
    func softWords() {
        var scene = Scene(playing: -54)
        scene.say("ask about", -35)
        scene.say("the", -52, .distant)
        scene.say("price too", -35)
        scene.say("of all that", -52, .distant)
        scene.say("please call", -35)
        scene.say("right now", -52, .distant)
        scene.pause(0.7)
        scene.say("welcome back to the show", -52, .distant)
        #expect(scene.kept() == "ask about the price too of all that please call right now")
    }

    @Test("soft words of the person stay while a video in the pauses goes", arguments: [
        ("one word between two pauses", "yes", -46.0, Scene.Voice.close),
        ("a whisper", "use the small green can", -54, .whisper),
        ("a soft voice close by", "use the small green can", -54, .close)
    ])
    fileprivate func ownSoftWords(_ name: String, text: String, level: Double, voice: Scene.Voice) {
        var scene = Scene(noise: -76, playing: -58)
        scene.say("please water the plants", -35)
        scene.pause(0.8)
        scene.say(text, level, voice)
        scene.pause(0.8)
        scene.say("welcome back to the show today we visit an island far out in the sea and look for birds that nest there", -56, .distant)
        #expect(scene.kept() == "please water the plants \(text)", "\(name)")
    }

    @Test("a video that runs straight into the person's soft or whispered sentence does not take it along", arguments: [
        ("soft", -46.0, Scene.Voice.distant), ("whispered", -56, .whisper)
    ])
    fileprivate func videoAroundSoftSentence(_ name: String, level: Double, voice: Scene.Voice) {
        // The soft sentence rings on like the video, because the video plays on beneath it.
        var scene = Scene(noise: -76, playing: -58)
        scene.say("please water the plants before you leave", -35)
        scene.pause(0.7)
        scene.say("welcome back to the show today we visit", -56, .distant)
        scene.say("use the small green can", level, voice)
        scene.say("an island far out in the sea and look for birds that nest there", -56, .distant)
        let kept = scene.kept()
        #expect(kept.contains("use the small green can"), "\(name)")
        #expect(kept.hasPrefix("please water the plants before you leave") && !kept.contains("welcome back") && !kept.contains("birds"), "\(name)")
    }

    @Test("in a quiet room every word stays, also of somebody farther away who joins in")
    func quietRoom() {
        for playing in [nil, -54.0] {
            var scene = Scene(playing: playing)
            scene.say("please water the plants", -35)
            scene.pause(1.2)
            // A short noise is not a video that plays on.
            scene.playing = -54
            scene.pause(0.3)
            scene.playing = playing
            scene.say("and do not forget the small one in the hall", -52, .distant)
            scene.pause(1.2)
            scene.say("use the green can", -35)
            #expect(scene.kept() == "please water the plants" + (playing == nil ? " and do not forget the small one in the hall" : "")
                + " use the green can")
        }
    }

    @Test("traffic or a fan is not a video: a softer sentence of the person or of somebody close by stays")
    func noiseWithoutVoices() {
        for noise in [true, false] {
            var scene = Scene(playing: -54)
            scene.playsNoise = noise
            scene.say("please water the plants", -35)
            scene.pause(1.2)
            scene.say("and do not forget the small one in the hall", -52, .distant)
            scene.pause(1.2)
            scene.say("use the green can", -35)
            #expect(scene.kept() == "please water the plants" + (noise ? " and do not forget the small one in the hall" : "") + " use the green can")
        }
    }

    @Test("a video in short pieces goes, a soft voice close by in short pieces stays")
    func shortPieces() {
        for voice in [Scene.Voice.distant, .close] {
            var scene = Scene(playing: -54)
            for (own, soft) in [("please water", "welcome back"), ("the plants", "today we"), ("at noon", "visit an")] {
                scene.say(own, -35)
                scene.pause(0.6)
                scene.say(soft, -52, voice)
                scene.pause(0.6)
            }
            #expect(scene.kept() == (voice == .distant ? "please water the plants at noon"
                : "please water welcome back the plants today we at noon visit an"))
        }
    }

    @Test("knocks during a few words do not make the other words distant")
    func knocks() {
        var scene = Scene(noise: -65, playing: -47)
        scene.say("please water all the", -45, knock: -24)
        scene.pause(0.6)
        scene.say("plants and then go home", -45, .distant)
        #expect(scene.kept() == "please water all the plants and then go home")
    }

    @Test("too little to compare, no sound, or times outside the sound keep all words")
    func nothingToCompare() {
        var scene = Scene(playing: -54)
        scene.say("yes", -35)
        scene.say("welcome back to the show", -52, .distant)
        #expect(scene.kept() == "yes welcome back to the show", "One loud word may be a door")
        var short = Scene(playing: -54)
        short.say("yes of course", -35)
        short.pause(0.6)
        short.say("welcome back to the show", -52, .distant)
        #expect(short.kept() == "yes of course welcome back to the show", "Less than a second says too little about the person")
        var few = Scene(playing: -54)
        few.say("please water the plants", -35)
        few.pause(0.6)
        few.say("back to you", -52, .distant)
        #expect(few.kept() == "please water the plants back to you", "Three soft words say too little about the room")
        #expect(NearVoice().keeps([]) == [])
        #expect(NearVoice().keeps(scene.words) == [Bool](repeating: true, count: 6))
        var near = NearVoice()
        near.add(scene.pcm())
        for time in [-1.0, -1e300, 900, 1e300, .infinity, .nan] {
            #expect(!near.keeps(scene.words + [HeardWord(text: "x", start: time, end: time)]).contains(false))
        }
    }
}

// MARK: In the live stream

/// Answers with the words of a scene once all of its sound has arrived.
private final class SceneConnection: RealtimeWebSocketConnection, @unchecked Sendable {
    private let state: OSAllocatedUnfairLock<(sent: Data, closing: Bool, answers: [String])>
    private let expected: Int

    init(answers: [String], expected: Int) {
        state = OSAllocatedUnfairLock(initialState: (Data(), false, answers))
        self.expected = expected
    }

    var sent: Data { state.withLock { $0.sent } }
    func sendText(_ text: String) async throws { if text.contains("CloseStream") { state.withLock { $0.closing = true } } }
    func sendData(_ data: Data) async throws { state.withLock { $0.sent.append(data) } }
    func receiveText() async throws -> String {
        while true {
            let next: String? = state.withLock { [expected] state in
                if state.sent.count >= expected, !state.answers.isEmpty { return state.answers.removeFirst() }
                return state.closing && state.answers.isEmpty ? #"{"type":"Metadata"}"# : nil
            }
            if let next { return next }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
    func close() {}
}

private struct SceneFactory: RealtimeWebSocketFactory {
    let connection: SceneConnection
    func connect(request: URLRequest) -> any RealtimeWebSocketConnection { connection }
}

@Suite("Distant voices in the live stream")
struct NearVoiceStreamTests {
    private func answer(_ words: [HeardWord], final: Bool = true, transcript: String? = nil) throws -> String {
        let alternative: [String: Any] = [
            "transcript": transcript ?? words.map(\.text).joined(separator: " "),
            "words": words.map { ["word": $0.text.lowercased(), "punctuated_word": $0.text, "start": $0.start, "end": $0.end] as [String: Any] }
        ]
        let object: [String: Any] = ["type": "Results", "is_final": final, "channel": ["alternatives": [alternative]]]
        return String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }

    private func run(on: Bool, answers: (Scene) throws -> [String]) async throws -> (TranscriptionResult, [String], sentAll: Bool) {
        var scene = Scene(playing: -54)
        scene.say("Pay $80 on Friday.", -35)
        scene.pause(0.6)
        scene.say("Welcome back to the show.", -52, .distant)
        let pcm = scene.pcm()
        let connection = SceneConnection(answers: try answers(scene), expected: pcm.count)
        let live = OSAllocatedUnfairLock(initialState: [String]())
        let streamer = DeepgramRealtimeStreamer(apiKey: "test", nearVoiceOnly: on, factory: SceneFactory(connection: connection)) { text in
            live.withLock { $0.append(text) }
        }
        await streamer.start()
        for start in stride(from: 0, to: pcm.count, by: 3_200) { streamer.enqueuePCM16_16kHz(pcm.subdata(in: start..<min(start + 3_200, pcm.count))) }
        let result = try await streamer.finish(timeoutSeconds: 4)
        return (result, live.withLock { $0 }, connection.sent == pcm)
    }

    @Test("the text and the live words leave the video out, and all of the sound is still sent")
    func leavesOut() async throws {
        let (result, live, sentAll) = try await run(on: true) { scene in
            [try answer(Array(scene.words[..<4])), try answer(Array(scene.words[4...]), final: false), try answer(Array(scene.words[4...]))]
        }
        #expect(result.text == "Pay $80 on Friday.")
        #expect(result.model == "deepgram-nova-3+near5+realtime", "History tells how many words were left out")
        #expect(live == ["Pay $80 on Friday."])
        #expect(sentAll)
    }

    @Test("switched off, every word arrives")
    func switchedOff() async throws {
        let (result, _, sentAll) = try await run(on: false) { scene in [try answer(scene.words)] }
        #expect(result.text == "Pay $80 on Friday. Welcome back to the show.")
        #expect(result.model == "deepgram-nova-3+realtime")
        #expect(sentAll)
    }

    @Test("text that its words do not add up to is used as it came")
    func mismatch() async throws {
        let (result, _, _) = try await run(on: true) { scene in [try answer(scene.words, transcript: "Pay eighty dollars. Welcome back.")] }
        #expect(result.text == "Pay eighty dollars. Welcome back.")
        #expect(result.model == "deepgram-nova-3+realtime")
    }

    @Test("the switch is off until somebody switches it on, and then stays on")
    func setting() throws {
        #expect(try !JSONDecoder().decode(CloudConfig.self, from: Data("{}".utf8)).nearVoiceOnly)
        var config = CloudConfig()
        #expect(!config.nearVoiceOnly)
        config.nearVoiceOnly = true
        #expect(try JSONDecoder().decode(CloudConfig.self, from: JSONEncoder().encode(config)).nearVoiceOnly)
    }

    /// The whole way of a dictation, with a live service that heard the person and a video, and a saved
    /// recording in which every word is heard.
    private func withCoordinator(on: Bool, whileListening: @escaping @Sendable () throws -> Void = {},
                                 isolation: isolated (any Actor)? = #isolation, _ body: (DictationCoordinator, Speaker, URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-near-voice-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var scene = Scene(playing: -54)
        scene.say("Pay $80 on Friday.", -35)
        scene.pause(0.6)
        scene.say("Welcome back to the show.", -52, .distant)
        let pcm = scene.pcm()
        let file = Data(#"{"results":{"channels":[{"alternatives":[{"transcript":"Pay $80 on Friday. Welcome back to the show."}]}]}}"#.utf8)
        var config = CloudConfig(deepgramKey: "d")
        config.nearVoiceOnly = on
        let connection = SceneConnection(answers: [try answer(scene.words)], expected: pcm.count)
        let coordinator = DictationCoordinator(
            database: try FlowDatabase(rootDirectory: root), vault: KeychainVault(backend: FlakyKeychain(config), accessGroup: nil),
            transport: ScriptedTransport { request in
                guard request.url?.host() == "api.deepgram.com" else { return HTTPResponse(statusCode: 400, data: Data()) }
                try whileListening()
                return HTTPResponse(statusCode: 200, data: file)
            },
            polishLimit: { _ in 6 },
            liveFactory: SceneFactory(connection: connection)
        )
        let wav = root.appendingPathComponent("said.wav")
        try testWAV(seconds: 2).write(to: wav)
        try await body(coordinator, Speaker(pcm: pcm, connection: connection), wav)
    }

    private struct Speaker {
        let pcm: Data
        let connection: SceneConnection

        /// Says the scene and returns once all of it was sent, because the connection starts by itself a moment later.
        func speak(into streamer: (any RealtimeTranscriptionStreamer)?) async throws -> any RealtimeTranscriptionStreamer {
            let streamer = try #require(streamer)
            streamer.enqueuePCM16_16kHz(pcm)
            let deadline = ContinuousClock.now + .seconds(20)
            while connection.sent.count < pcm.count, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            return streamer
        }
    }

    @Test("a dictation follows the switch, and changing selected text by voice always uses every voice")
    func whoLeavesOut() async throws {
        for (on, everyVoice, text) in [(true, false, "Pay $80 on Friday."), (true, true, "Pay $80 on Friday. Welcome back to the show."),
                                       (false, false, "Pay $80 on Friday. Welcome back to the show.")] {
            try await withCoordinator(on: on) { coordinator, speaker, _ in
                let result = try await speaker.speak(into: coordinator.startStreamingSession(keepsEveryVoice: everyVoice)).finish()
                #expect(result.text == text)
            }
        }
    }

    @Test("a meeting keeps every voice, also with the switch on")
    func meetings() async throws {
        try await withCoordinator(on: true) { coordinator, _, wav in
            let text = try await coordinator.transcribeMeetingChunk(audioURL: wav)
            #expect(text == "Pay $80 on Friday. Welcome back to the show.")
        }
    }

    @Test("Retry brings the left-out words back into the dictation and its note, and is offered only while words are missing")
    func everyVoice() async throws {
        try await withCoordinator(on: true) { coordinator, speaker, wav in
            let streamer = try await speaker.speak(into: coordinator.startStreamingSession())
            let first = try await coordinator.processRecording(requestID: "n", audioURL: wav, source: .iPhoneNote, durationMS: 2_000,
                                                               saveToNotes: true, activeStreamer: streamer)
            #expect(first.rawText == "Pay $80 on Friday.")
            let saved = try #require(coordinator.database.historyItem(id: "n"))
            #expect(saved.leftOutWords == 5 && saved.canRetryWithEveryVoice && !saved.canRetry && !saved.needsAttention)
            #expect(coordinator.notice(for: first) == "5 words of distant voices left out")

            let again = try await coordinator.retryFailedItem(id: "n")
            #expect(again.rawText == "Pay $80 on Friday. Welcome back to the show.")
            let item = try #require(coordinator.database.historyItem(id: "n"))
            #expect(item.rawText == again.rawText && item.deliveredText == again.text && item.state == .savedToNotes)
            #expect(item.leftOutWords == 0 && !item.canRetryWithEveryVoice)
            #expect(coordinator.database.listNotes().first?.body == again.text)
            #expect(coordinator.notice(for: again) == nil)
        }
    }

    @Test("left-out words are said beside a refused style or news that is told once, and never in place of them")
    func leftOutNotice() async throws {
        try await withCoordinator(on: true) { coordinator, _, _ in
            let database = coordinator.database
            func said(_ near: String, _ notice: String? = nil) -> String? {
                let item = HistoryItem(id: "a", source: .macDictation, state: .delivered, rawText: "Pay $80.", deliveredText: "Pay $80.",
                                       asrModel: "deepgram-nova-3\(near)+realtime")
                return coordinator.notice(for: DictationPipelineResult(item: item, text: "Pay $80.", rawText: "Pay $80.", polished: false,
                                                                       styleNotice: notice))
            }
            #expect(said("") == nil && said("+near0") == nil)
            #expect(said("+near1") == "1 word of a distant voice left out")
            let refused = "Kept your words. Professional was not available."
            #expect(said("", refused) == refused)
            #expect(said("+near5", refused) == refused + "\n5 words of distant voices left out")
            // A default style was deleted on the other device.
            var mine = ToneProfile(id: "mine", name: "Mine", instructions: "Plain words.", updatedAt: Date(), freedom: .light)
            try database.upsertTone(mine)
            for place in StylePlace.allCases { try database.setDefaultStyle("mine", for: place) }
            mine.deletedAt = Date()
            mine.updatedAt = Date().addingTimeInterval(1)
            var arriving = EncryptedGistSync().exportLocalSnapshot(from: database)
            arriving.tones = [mine]
            try database.importSnapshot(arriving)
            #expect(said("+near5") == "“Mine” was deleted, so Automatic is used instead.\n5 words of distant voices left out")
            #expect(said("+near5") == "5 words of distant voices left out", "The news is told once, the words every time")
        }
    }

    @Test("a note edited by hand stays, and Retry says where the words are")
    func everyVoiceBesideAnEdit() async throws {
        try await withCoordinator(on: true) { coordinator, _, wav in
            let database = coordinator.database
            try FileManager.default.copyItem(at: wav, to: database.recordingsDirectory.appendingPathComponent("n.wav"))
            try database.savePipelineHistory(leftOut("n", source: .iPhoneNote, state: .savedToNotes),
                                             note: QuickNote(id: "n", title: "Bill", body: "Pay it on Monday."))
            let result = try await coordinator.retryFailedItem(id: "n")
            #expect(result.styleNotice?.contains("under Original") == true)
            #expect(database.listNotes().first?.body == "Pay it on Monday.")
            #expect(database.historyItem(id: "n")?.rawText == "Pay $80 on Friday. Welcome back to the show.")
        }
    }

    @MainActor private final class Actions: RecordActions {
        let coordinator: DictationCoordinator
        var playingHistoryID: String?
        init(_ coordinator: DictationCoordinator) { self.coordinator = coordinator }
        func togglePlayback(for item: HistoryItem) -> String? { nil }
        func copyText(_ text: String) {}
        func retryRecording(id: String) async -> RetryResult {
            do { return .done(notice: try await coordinator.retryFailedItem(id: id).styleNotice) } catch { return .failed(error.localizedDescription) }
        }
    }

    @Test("what the wand made of a voice note stays when every voice comes back, and Undo still works")
    @MainActor func everyVoiceAfterTheWand() async throws {
        try await withCoordinator(on: true) { coordinator, speaker, wav in
            let streamer = try await speaker.speak(into: coordinator.startStreamingSession())
            _ = try await coordinator.processRecording(requestID: "n", audioURL: wav, source: .iPhoneNote, durationMS: 2_000,
                                                       saveToNotes: true, activeStreamer: streamer)
            #expect(coordinator.database.historyItem(id: "n")?.isAsWritten == true)
            let model = RecordsModel(coordinator: coordinator, archive: MeetingArchive(directory: coordinator.database.rootDirectory, profileID: UUID()),
                                     autosaveDelay: .seconds(600), undoTime: .seconds(600))
            let actions = Actions(coordinator)
            model.actions = actions
            model.cleaner = { _, _ in "The bill is due on Friday." }
            model.reload()
            model.open(.note("n"))
            let record = FlowRecord.note(try #require(model.notes.first)), said = model.words(of: record)
            await model.cleanUp(record)
            let item = try #require(coordinator.database.historyItem(id: "n"))
            #expect(item.deliveredText == "The bill is due on Friday." && item.canRetryWithEveryVoice && !item.isAsWritten)

            await model.retry(item)
            #expect(model.notes.first?.body == "The bill is due on Friday." && model.problem?.contains("under Original") == true)
            #expect(model.openedRecording?.rawText == "Pay $80 on Friday. Welcome back to the show.")
            model.undoWand(record)
            #expect(model.words(of: record) == said && said != "The bill is due on Friday.")
        }
    }

    @Test("a rewrite made while Retry listens is not overwritten")
    func everyVoiceDuringARewrite() async throws {
        let rewrite = OSAllocatedUnfairLock(initialState: (@Sendable () throws -> Void)?.none)
        try await withCoordinator(on: true, whileListening: { try rewrite.withLock { $0 }?() }) { coordinator, _, wav in
            let database = coordinator.database
            try FileManager.default.copyItem(at: wav, to: database.recordingsDirectory.appendingPathComponent("n.wav"))
            try database.upsertHistory(leftOut("n", source: .macDictation, state: .delivered))
            rewrite.withLock { $0 = {
                guard var item = database.historyItem(id: "n") else { return }
                item.deliveredText = "The bill is due on Friday."
                try database.upsertHistory(item)
            } }
            await #expect(throws: CloudError.self) { try await coordinator.retryFailedItem(id: "n") }
            let item = try #require(database.historyItem(id: "n"))
            #expect(item.deliveredText == "The bill is due on Friday." && item.canRetryWithEveryVoice)
        }
    }

    private func leftOut(_ id: String, source: AudioSourceKind, state: FlowRequestState) -> HistoryItem {
        HistoryItem(id: id, source: source, state: state, rawText: "Pay $80 on Friday.", deliveredText: "Pay $80 on Friday.",
                    audioRelPath: "\(id).wav", asrModel: "deepgram-nova-3+near5+realtime", durationMS: 2_000)
    }

    @Test("without the recording, or when the service fails, the dictation keeps its text")
    func everyVoiceFails() async throws {
        try await withCoordinator(on: true) { coordinator, _, _ in
            var item = HistoryItem(id: "x", source: .macDictation, state: .delivered, rawText: "Pay $80.", deliveredText: "Pay $80.",
                                   asrModel: "deepgram-nova-3+near12+realtime")
            #expect(item.leftOutWords == 12 && !item.canRetryWithEveryVoice, "Its recording was cleaned up")
            item.audioRelPath = "gone.wav"
            try coordinator.database.upsertHistory(item)
            await #expect(throws: (any Error).self) { try await coordinator.retryFailedItem(id: "x") }
            #expect(coordinator.database.historyItem(id: "x")?.deliveredText == "Pay $80.")
        }
    }
}
