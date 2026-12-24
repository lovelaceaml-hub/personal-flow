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

    mutating func pause(_ seconds: Double) {
        let size = playing.map { pow(10, $0 / 20) } ?? 0
        samples += (0..<Int(seconds * 16_000)).map { size * sin(2 * .pi * 260 * Double($0) / 16_000) * 1.4 }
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
        // Without any pause it takes six seconds to know that it is not just one soft sentence.
        for (video, goes) in [("welcome back to the show today we visit an island", false),
                              ("welcome back to the show today we visit an island far out in the sea and look for birds that nest there", true)] {
            var other = Scene()
            other.say(video, -52, .distant)
            other.say("please water the plants", -35)
            #expect(other.kept() == (goes ? "" : video + " ") + "please water the plants")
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
        #expect(result.model == "deepgram-nova-3+near+realtime", "History tells which dictations had words left out")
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

    @Test("the switch is on for saved settings from before it existed, and stays off once switched off")
    func setting() throws {
        #expect(try JSONDecoder().decode(CloudConfig.self, from: Data("{}".utf8)).nearVoiceOnly)
        var config = CloudConfig()
        config.nearVoiceOnly = false
        #expect(try !JSONDecoder().decode(CloudConfig.self, from: JSONEncoder().encode(config)).nearVoiceOnly)
    }
}
