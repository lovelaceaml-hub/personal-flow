@preconcurrency import AVFoundation
import PersonalFlowContracts
import Testing
@testable import AppCore

@Suite("Quick Note recording")
struct RecordingTests {
    // MARK: Decisions

    @Test("Stop, a call and an audio reset all finish and save a running note")
    func outsideEventsNeverCancel() {
        #expect(RecordingPolicy.response(to: .stopLink, isRecording: true) == .finish(.asked))
        #expect(RecordingPolicy.response(to: .interrupted, isRecording: true) == .finish(.interrupted))
        #expect(RecordingPolicy.response(to: .audioReset, isRecording: true) == .finish(.audioReset))
        #expect(RecordingPolicy.response(to: .inputChanged, isRecording: true) == .rebuildInput)
        // Links from an old Live Activity arrive when nothing is recording.
        for event in [RecordingPolicy.Event.stopLink, .interrupted, .audioReset, .inputChanged] {
            #expect(RecordingPolicy.response(to: event, isRecording: false) == .ignore)
        }
    }

    @Test("An ending the person did not ask for is explained")
    func endingsAreExplained() {
        #expect(RecordingPolicy.EndReason.asked.notice == nil)
        for reason in [RecordingPolicy.EndReason.interrupted, .audioReset, .inputLost, .limit] {
            #expect(reason.notice?.contains("saved") == true)
        }
    }

    @Test("Only a capture without any speech is thrown away")
    func outcomes() {
        func outcome(seconds: Double = 5, peak: Float = 0.3, complete: Bool = true) -> RecordingPolicy.Outcome {
            RecordingPolicy.outcome(of: CapturedAudio(url: URL(filePath: "/x.wav"), seconds: seconds, peak: peak, complete: complete))
        }
        func keptCode(_ outcome: RecordingPolicy.Outcome) -> String? {
            if case .keepForRetry(let code, _) = outcome { code } else { nil }
        }
        #expect(outcome() == .transcribe)
        #expect(keptCode(outcome(complete: false)) == "audio_incomplete")
        #expect(keptCode(outcome(peak: 0.005)) == "audio_quiet")
        #expect(outcome(seconds: 0.1) == .discard)
        #expect(outcome(peak: 0) == .discard)
        #expect(RecordingPolicy.outcome(of: nil) == .discard)
    }

    @Test("A microphone that stops delivering audio is noticed, a slow start is not")
    func stall() {
        var stall = CaptureStall(now: 100)
        let readings: [(captured: Double, now: Double)] = [(0, 103), (1, 104), (1, 108), (1, 109)]
        var results: [Bool] = []
        for reading in readings { results.append(stall.isStalled(captured: reading.captured, now: reading.now)) }
        #expect(results == [false, false, false, true])
    }

    @Test("A new note can be recorded while earlier ones are transcribed")
    func overlappingNotes() {
        var notes = NoteActivity()
        #expect(notes.state == .idle && notes.canRecord)
        notes.startRecording("one")
        #expect(notes.state == .recording && !notes.canRecord)
        notes.stopRecording(transcribing: true)
        #expect(notes.state == .processing && notes.canRecord)

        notes.startRecording("two")
        #expect(notes.recording == "two")
        // The first note's answer must not end the second recording.
        notes.finishTranscribing("one")
        #expect(notes.state == .recording && notes.recording == "two")
        notes.stopRecording(transcribing: true)
        notes.finishTranscribing("two")
        #expect(notes.state == .idle)

        notes.startRecording("cancelled")
        notes.stopRecording(transcribing: false)
        #expect(notes.state == .idle)
    }

    @Test("A note that cannot start says why")
    func refusedNotes() {
        #expect(NoteActivity.refusal(meeting: false, microphoneCheck: false) == nil)
        #expect(NoteActivity.refusal(meeting: true, microphoneCheck: false)?.contains("meeting") == true)
        #expect(NoteActivity.refusal(meeting: false, microphoneCheck: true)?.contains("microphone check") == true)
    }

    // MARK: Files

    private func buffer(rate: Double, channels: AVAudioChannelCount = 1, frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        for channel in 0..<Int(channels) {
            for frame in 0..<Int(frames) { buffer.floatChannelData![channel][frame] = sin(Float(frame) * 0.05) * 0.5 }
        }
        return buffer
    }

    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pf-recording-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    @Test("AirPods connecting mid-note continue the same file")
    func formatChange() throws {
        try withFolder { folder in
            let url = folder.appendingPathComponent("note.wav")
            let writer = try RecordingWriter(url: url)
            for _ in 0..<10 { writer.append(try buffer(rate: 48_000, frames: 4_800)) }
            for _ in 0..<10 { writer.append(try buffer(rate: 24_000, channels: 2, frames: 2_400)) }
            let captured = writer.close()
            #expect(captured.complete)
            #expect(abs(captured.seconds - 2) < 0.05)
            #expect(abs(Double(try AVAudioFile(forReading: url).length) / 16_000 - captured.seconds) < 0.001)
        }
    }

    @Test("A buffer that fails keeps the audio around it, ready for Retry")
    func badBufferKeepsRecording() throws {
        try withFolder { folder in
            let database = try FlowDatabase(rootDirectory: folder)
            let coordinator = DictationCoordinator(database: database, vault: KeychainVault(backend: EmptyKeychain(), accessGroup: nil))
            let url = database.recordingsDirectory.appendingPathComponent("note.wav")
            let writer = try RecordingWriter(url: url, makeConverter: { from, to in
                from.sampleRate == 8_000 ? nil : AVAudioConverter(from: from, to: to)
            })
            for _ in 0..<10 { writer.append(try buffer(rate: 48_000, frames: 4_800)) }
            writer.append(try buffer(rate: 8_000, frames: 800))
            for _ in 0..<10 { writer.append(try buffer(rate: 48_000, frames: 4_800)) }
            let captured = writer.close()
            #expect(!captured.complete)
            #expect(captured.seconds > 1.9)

            guard case .keepForRetry(let code, let message) = RecordingPolicy.outcome(of: captured) else {
                Issue.record("The recording was not kept."); return
            }
            try coordinator.saveForRetry(requestID: "note", audioURL: url, source: .iPhoneNote, code: code, message: message)
            let item = try #require(database.historyItem(id: "note"))
            #expect(item.canRetry)
            #expect(item.errorMessage == message)
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test("Cancel keeps a note of 3 seconds or more for Retry, sends nothing, and leaves an earlier note alone")
    func cancelKeepsLongerNotes() throws {
        try withFolder { folder in
            let database = try FlowDatabase(rootDirectory: folder)
            let coordinator = DictationCoordinator(database: database, vault: KeychainVault(backend: EmptyKeychain(), accessGroup: nil))
            try database.upsertHistory(HistoryItem(id: "earlier", source: .iPhoneNote, state: .transcribing, audioRelPath: "earlier.wav"))
            var activity = NoteActivity()
            activity.startRecording("earlier")
            activity.stopRecording(transcribing: true)

            func cancel(_ id: String, tenths: Int) throws -> (DictationCoordinator.CancelledRecording, URL) {
                activity.startRecording(id)
                let url = database.recordingsDirectory.appendingPathComponent("\(id).wav")
                let writer = try RecordingWriter(url: url)
                for _ in 0..<tenths { writer.append(try buffer(rate: 48_000, frames: 4_800)) }
                let result = RecordingPolicy.cancel(writer.close(), requestID: id, coordinator: coordinator)
                activity.stopRecording(transcribing: false)
                return (result, url)
            }

            let (long, longURL) = try cancel("long", tenths: 40)
            #expect(long == .kept)
            let item = try #require(database.historyItem(id: "long"))
            #expect(item.state == .cancelled && item.source == .iPhoneNote)
            #expect(item.canRetry && !item.needsRetry)
            #expect(item.errorMessage?.contains("The iPhone keeps the recording") == true)
            #expect(FileManager.default.fileExists(atPath: longURL.path))
            #expect(!item.needsRecovery && !item.needsAttention)
            #expect(coordinator.automaticRetryItems().isEmpty)

            let (short, shortURL) = try cancel("short", tenths: 20)
            #expect(short == .dropped)
            #expect(database.historyItem(id: "short") == nil)
            #expect(!FileManager.default.fileExists(atPath: shortURL.path))

            #expect(database.historyItem(id: "earlier")?.state == .transcribing)
            #expect(activity.state == .processing)
            activity.finishTranscribing("earlier")
            #expect(activity.state == .idle)
            #expect(RecordingPolicy.cancel(nil, requestID: "none", coordinator: coordinator) == .dropped)
        }
    }

    @Test("A continuous dictation is in Records before a keyboard hears that it ended")
    func continuousDictationEndings() throws {
        try withFolder { folder in
            let database = try FlowDatabase(rootDirectory: folder)
            let coordinator = DictationCoordinator(database: database, vault: KeychainVault(backend: EmptyKeychain(), accessGroup: nil))
            let store = ContinuousDictationStore(database: database)

            func end(_ reason: RecordingPolicy.EndReason, asked: Bool, tenths: Int = 40, gain: Float = 1) throws -> (String, Bool) {
                let request = try #require(try store.request())
                try store.begin(try #require(store.takeRequest()))
                let writer = try RecordingWriter(url: coordinator.continuousRecording(request.id))
                for _ in 0..<tenths {
                    let audio = try buffer(rate: 48_000, frames: 4_800)
                    for frame in 0..<4_800 { audio.floatChannelData![0][frame] *= gain }
                    writer.append(audio)
                }
                if asked { #expect(store.finish(request.id)) }
                let saved = RecordingPolicy.close(writer.close(), dictation: request.id, styleID: nil, reason: reason,
                                                  askedByKeyboard: asked, coordinator: coordinator, store: store)
                return (request.id, saved)
            }

            let (finished, saved) = try end(.asked, asked: true)
            #expect(saved && database.historyItem(id: finished)?.source == .iPhoneKeyboard)
            #expect(store.claim(finished)?.isComplete == true)

            for reason in [RecordingPolicy.EndReason.asked, .interrupted, .audioReset, .inputLost, .limit, .appClosed] {
                let (id, saved) = try end(reason, asked: false)
                #expect(saved && database.historyItem(id: id)?.canRetry == true)
                #expect(store.claim(id) == nil)
                let news = try #require(store.takeNews())
                #expect(news.id == id && news.isSaved)
            }

            // Silence and a stray tap are never typed, also when a keyboard asked.
            let (quiet, quietSaved) = try end(.asked, asked: true, gain: 0.005)
            #expect(quietSaved && store.claim(quiet) == nil && store.takeNews()?.ending == .tooQuiet)
            let (short, shortSaved) = try end(.asked, asked: true, tenths: 1)
            #expect(!shortSaved && store.claim(short) == nil && store.takeNews()?.ending == .noSpeech)
            #expect(!FileManager.default.fileExists(atPath: coordinator.continuousRecording(short).path))
            // One that could not be added to Records says so instead of only "stopped".
            let request = try #require(try store.request())
            try store.begin(try #require(store.takeRequest()))
            let lost = CapturedAudio(url: folder.appendingPathComponent("missing/none.wav"), seconds: 4, peak: 0.5, complete: true)
            #expect(!RecordingPolicy.close(lost, dictation: request.id, styleID: nil, reason: .asked, askedByKeyboard: false,
                                           coordinator: coordinator, store: store))
            #expect(store.takeNews()?.ending == .notSaved)
        }
    }

    @Test("A continuous dictation warns once, ends by itself, and does what a keyboard asks")
    func dictationWatch() {
        typealias Step = DictationWatch.Step
        /// Half a second at a time until something ends it. Audio stops growing at `audioEnds`.
        func run(until audioEnds: Double = .infinity, asked: @escaping (Double) throws -> ContinuousDictation.Phase? = { _ in .recording })
            -> (steps: [(Double, Step)], end: Double) {
            var watch = DictationWatch(now: 100)
            var steps: [(Double, Step)] = []
            for turn in 1...700 {
                let time = Double(turn) / 2
                let step = watch.step(seconds: min(time, audioEnds), now: 100 + time) { try asked(time) }
                if step != .goOn { steps.append((time, step)) }
                if case .finish = step { return (steps, time) }
                if step == .cancel { return (steps, time) }
            }
            return (steps, .infinity)
        }

        let full = run()
        #expect(full.end == 300 && full.steps.last?.1 == .finish(.limit, askedByKeyboard: false))
        #expect(full.steps.filter { $0.1 == .showSign(endsSoon: true, warns: true) }.map(\.0) == [270])
        #expect(full.steps.first?.1 == .showSign(endsSoon: false, warns: false))
        // The sign goes stale after 45 seconds.
        #expect(zip([0] + full.steps.map(\.0), full.steps.map(\.0)).allSatisfy { $1 - $0 <= 20 })

        #expect(run(until: 30).steps.last?.1 == .finish(.inputLost, askedByKeyboard: false))
        #expect(run(until: 30).end == 35)
        #expect(run { $0 < 10 ? .recording : .finishing }.steps.last?.1 == .finish(.asked, askedByKeyboard: true))
        #expect(run { $0 < 10 ? .recording : .cancelling }.steps.last?.1 == .cancel)
        #expect(run { $0 < 10 ? .recording : nil }.steps.last?.1 == .finish(.interrupted, askedByKeyboard: false))
        // A busy file ends nothing by itself, and the limit still holds.
        #expect(run { _ in throw ContinuousDictationStore.StoreError.locked }.end == 300)
    }

    @Test("A continuous dictation holds the microphone like a note, and is not one")
    func dictationHoldsTheMicrophone() {
        var activity = NoteActivity()
        activity.startRecording("d", isDictation: true)
        #expect(activity.state == .recording && !activity.canRecord && activity.isDictation)
        activity.stopRecording(transcribing: false)
        #expect(activity.state == .idle && !activity.isDictation)
        activity.startRecording("note")
        #expect(!activity.isDictation)
    }

    @Test("Changing files mid-recording does not miss a sample")
    func rotation() throws {
        try withFolder { folder in
            let format = try #require(DictationAudioFormat.processingFormat())
            let writer = try RecordingWriter(url: folder.appendingPathComponent("0.wav"))
            var parts: [CapturedAudio] = []
            var next: Int16 = 0
            for index in 0..<30 {
                let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_000))
                buffer.frameLength = 1_000
                for frame in 0..<1_000 { buffer.int16ChannelData![0][frame] = next; next += 1 }
                writer.append(buffer)
                if index == 9 || index == 19 { parts.append(try writer.rotate(to: folder.appendingPathComponent("\(index).wav"))) }
            }
            parts.append(writer.close())
            #expect(parts.map(\.seconds) == [0.625, 0.625, 0.625])
            let samples = try parts.flatMap { part -> [Int16] in
                let file = try AVAudioFile(forReading: part.url, commonFormat: .pcmFormatInt16, interleaved: false)
                let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)))
                try file.read(into: buffer)
                return Array(UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength)))
            }
            #expect(samples == Array(0..<30_000))
        }
    }
}

struct EmptyKeychain: KeychainBackend {
    func readData(service: String, account: String, accessGroup: String?) throws -> Data? { nil }
    func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws {}
}
