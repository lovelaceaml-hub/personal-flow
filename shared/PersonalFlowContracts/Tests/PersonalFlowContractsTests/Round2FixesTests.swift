import Foundation
import Testing
@testable import PersonalFlowContracts

// Round 2 review fixes: bounded realtime streams, the OpenAI commit rule, the numeric and snippet
// guards, and the orphan recording sweep. Each test here fails on the round 1 code.

/// A socket whose behaviour each test sets. `stallTextsContaining` makes sendText suspend forever for
/// matching frames. `failFirstData` makes the first binary send throw. `receiveText` never returns.
private final class ProbeConnection: RealtimeWebSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private let stallTextsContaining: String?
    private let failFirstData: Bool
    private var dataAttempts = 0

    init(stallTextsContaining: String? = nil, failFirstData: Bool = false) {
        self.stallTextsContaining = stallTextsContaining
        self.failFirstData = failFirstData
    }

    var attempts: Int { lock.withLock { dataAttempts } }

    func sendText(_ text: String) async throws {
        if let marker = stallTextsContaining, text.contains(marker) {
            try await Task.sleep(nanoseconds: 60_000_000_000)
        }
    }

    func sendData(_ data: Data) async throws {
        let attempt = lock.withLock { () -> Int in
            dataAttempts += 1
            return dataAttempts
        }
        if failFirstData && attempt == 1 {
            throw URLError(.networkConnectionLost)
        }
    }

    func receiveText() async throws -> String {
        try await Task.sleep(nanoseconds: 60_000_000_000)
        return ""
    }

    func close() {}
}

/// A scripted OpenAI-style socket. `respond` returns frames to deliver after each sent frame.
/// `stall` makes sendText suspend forever for matching frames.
private final class ScriptedRealtime: RealtimeWebSocketConnection, @unchecked Sendable {
    private let lock = NSLock()
    private var inbox: [String]
    private var sentTexts: [String] = []
    private let respond: @Sendable (String) -> [String]
    private let stall: @Sendable (String) -> Bool

    init(
        initial: [String],
        respond: @escaping @Sendable (String) -> [String],
        stall: @escaping @Sendable (String) -> Bool
    ) {
        self.inbox = initial
        self.respond = respond
        self.stall = stall
    }

    var sent: [String] { lock.withLock { sentTexts } }

    func sendText(_ text: String) async throws {
        lock.withLock { sentTexts.append(text) }
        if stall(text) {
            try await Task.sleep(nanoseconds: 60_000_000_000)
            return
        }
        let replies = respond(text)
        lock.withLock { inbox.append(contentsOf: replies) }
    }

    func sendData(_ data: Data) async throws {}

    func receiveText() async throws -> String {
        while true {
            if let next = lock.withLock({ inbox.isEmpty ? nil : inbox.removeFirst() }) {
                return next
            }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    func close() {}
}

private struct FixedFactory: RealtimeWebSocketFactory {
    let conn: any RealtimeWebSocketConnection
    func connect(request: URLRequest) -> any RealtimeWebSocketConnection { conn }
}

private func pcm16Silence(samples: Int) -> Data {
    Data(repeating: 0, count: samples * 2)
}

private func pcm16Loud(samples: Int, amplitude: Int16 = 3000) -> Data {
    let values = [Int16](repeating: amplitude, count: samples)
    return values.withUnsafeBufferPointer { Data(buffer: $0) }
}

private let openAICreated = #"{"type":"session.created"}"#
private let openAIUpdated = #"{"type":"session.updated"}"#
private func openAICommitted(_ id: String) -> String {
    #"{"type":"input_audio_buffer.committed","item_id":"\#(id)"}"#
}
private func openAICompleted(_ id: String, _ text: String) -> String {
    #"{"type":"conversation.item.input_audio_transcription.completed","item_id":"\#(id)","transcript":"\#(text)"}"#
}

@Suite("Round 2: bounded realtime streams")
struct RealtimeBoundsTests {
    @Test("An expired send budget does not start another operation")
    func expiredSendBudget() async {
        do {
            _ = try await BoundedSend.run(timeout: 0, timeoutMessage: "expired") {
                Issue.record("Operation ran after deadline")
            }
            Issue.record("Expired operation succeeded")
        } catch let error as CloudError {
            #expect(error.code == "stream_incomplete")
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("A cancelled caller does not wait for the socket deadline")
    func cancelledSend() async {
        let operation = Task {
            try await BoundedSend.run(timeout: 30, timeoutMessage: "deadline") {
                try await Task.sleep(for: .seconds(30))
            }
        }
        await Task.yield()
        operation.cancel()
        await #expect(throws: CancellationError.self) { try await operation.value }
    }

    @Test("A failed transcription event closes intake and forces file fallback")
    func providerFailureStopsIntake() async throws {
        let conn = ScriptedRealtime(
            initial: [openAICreated, openAIUpdated,
                      #"{"type":"conversation.item.input_audio_transcription.failed","error":{"code":"transcription_failed"}}"#],
            respond: { _ in [] }, stall: { _ in false }
        )
        let streamer = OpenAIRealtimeStreamer(apiKey: "test", factory: FixedFactory(conn: conn))
        await streamer.start()
        for _ in 0..<100 {
            streamer.enqueuePCM16_16kHz(Data(count: 16))
            if streamer.intake.counts.rejected > 0 { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(streamer.intake.counts.rejected > 0)
        do {
            _ = try await streamer.finish(timeoutSeconds: 1)
            Issue.record("Expected a file fallback")
        } catch let error as CloudError {
            #expect(error.code == "transcription_failed")
            #expect(error.retryable)
        }
    }


    @Test("Deepgram stops buffering audio after a send failure, so memory stops growing")
    func deepgramStopsBufferingAfterSendFailure() async throws {
        let conn = ProbeConnection(failFirstData: true)
        let streamer = DeepgramRealtimeStreamer(apiKey: "dg-test", factory: FixedFactory(conn: conn))
        await streamer.start()
        streamer.enqueuePCM16_16kHz(Data(repeating: 1, count: 3200))

        // Wait until the ingest loop has taken the chunk, failed, and closed the buffer.
        var spins = 0
        while conn.attempts < 1 && spins < 200 {
            try await Task.sleep(nanoseconds: 5_000_000)
            spins += 1
        }
        try await Task.sleep(nanoseconds: 100_000_000)

        let before = streamer.intake.counts.accepted
        for _ in 0..<1000 {
            streamer.enqueuePCM16_16kHz(Data(repeating: 1, count: 3200))
        }
        let after = streamer.intake.counts
        #expect(after.accepted == before, "no audio may be buffered once the stream has failed")
        #expect(after.rejected >= 1000)

        let started = Date()
        do {
            _ = try await streamer.finish(timeoutSeconds: 1.0)
            Issue.record("Expected finish to throw after the send failure")
        } catch let err as CloudError {
            #expect(err.code != "stream_unavailable")
        }
        #expect(Date().timeIntervalSince(started) < 1.0)
    }

    @Test("Deepgram finish returns stream_incomplete at its deadline when the end-of-stream send stalls")
    func deepgramStalledFinalizeIsBounded() async throws {
        let conn = ProbeConnection(stallTextsContaining: "Finalize")
        let streamer = DeepgramRealtimeStreamer(apiKey: "dg-test", factory: FixedFactory(conn: conn))
        await streamer.start()
        streamer.enqueuePCM16_16kHz(Data(repeating: 1, count: 3200))

        let started = Date()
        do {
            _ = try await streamer.finish(timeoutSeconds: 0.5)
            Issue.record("Expected stream_incomplete")
        } catch let err as CloudError {
            #expect(err.code == "stream_incomplete")
        }
        #expect(Date().timeIntervalSince(started) < 2.0)
    }

    @Test("OpenAI finish returns stream_incomplete at its deadline when an audio append stalls")
    func openAIStalledAppendIsBounded() async throws {
        let conn = ScriptedRealtime(
            initial: [openAICreated, openAIUpdated],
            respond: { _ in [] },
            stall: { $0.contains("input_audio_buffer.append") }
        )
        let streamer = OpenAIRealtimeStreamer(apiKey: "sk-test", factory: FixedFactory(conn: conn))
        await streamer.start()
        streamer.enqueuePCM16_16kHz(pcm16Loud(samples: 3200))

        let started = Date()
        do {
            _ = try await streamer.finish(timeoutSeconds: 0.5)
            Issue.record("Expected stream_incomplete")
        } catch let err as CloudError {
            #expect(err.code == "stream_incomplete")
        }
        #expect(Date().timeIntervalSince(started) < 2.0)
    }
}

@Suite("Round 2: OpenAI commit rule")
struct OpenAICommitRuleTests {

    @Test("finish commits unacknowledged speech that server VAD never reported, instead of dropping it")
    func commitsUnacknowledgedSpeech() async throws {
        let conn = ScriptedRealtime(
            initial: [openAICreated, openAIUpdated, openAICommitted("item_1"), openAICompleted("item_1", "Hello.")],
            respond: { text in
                text.contains("input_audio_buffer.commit")
                    ? [openAICommitted("item_2"), openAICompleted("item_2", "world.")]
                    : []
            },
            stall: { _ in false }
        )
        let streamer = OpenAIRealtimeStreamer(apiKey: "sk-test", factory: FixedFactory(conn: conn))
        await streamer.start()
        // Let the first phrase's committed and completed events be handled before the second phrase.
        try await Task.sleep(nanoseconds: 150_000_000)

        // Speech-level audio with no speech_started from the server: the onset was still arriving at release.
        streamer.enqueuePCM16_16kHz(pcm16Loud(samples: 3200))
        let result = try await streamer.finish(timeoutSeconds: 1.0)

        #expect(result.text == "Hello. world.")
        #expect(conn.sent.contains { $0.contains("input_audio_buffer.commit") })
    }

    @Test("finish does not commit trailing silence after an acknowledged phrase")
    func doesNotCommitTrailingSilence() async throws {
        let conn = ScriptedRealtime(
            initial: [openAICreated, openAIUpdated, openAICommitted("item_1"), openAICompleted("item_1", "Hello.")],
            respond: { text in
                text.contains("input_audio_buffer.commit")
                    ? [openAICommitted("item_2"), openAICompleted("item_2", "Thank you.")]
                    : []
            },
            stall: { _ in false }
        )
        let streamer = OpenAIRealtimeStreamer(apiKey: "sk-test", factory: FixedFactory(conn: conn))
        await streamer.start()
        try await Task.sleep(nanoseconds: 150_000_000)

        streamer.enqueuePCM16_16kHz(pcm16Silence(samples: 3200))
        let result = try await streamer.finish(timeoutSeconds: 1.0)

        #expect(result.text == "Hello.")
        #expect(!conn.sent.contains { $0.contains("input_audio_buffer.commit") })
    }
}

@Suite("Round 2: numeric and snippet guards")
struct NumericGuardTests {

    @Test("a polish that changes a dose (15 mg to 50 mg) is rejected")
    func dosageChangeIsCaught() {
        let res = TextPipeline.evaluateSemanticInvariant(rawDeterministic: "Take 15 mg today.", polishedCandidate: "Take 50 mg today.")
        #expect(res.triggered)
        #expect(res.reason == "dropped_protected_token")
    }

    @Test("a polish that changes a date is rejected")
    func dateChangeIsCaught() {
        let res = TextPipeline.evaluateSemanticInvariant(rawDeterministic: "Due 2026-12-07.", polishedCandidate: "Due 2026-12-17.")
        #expect(res.triggered)
    }

    @Test("an explicit correction may drop the number the speaker took back")
    func correctionMayDropNumber() {
        let res = TextPipeline.evaluateSemanticInvariant(
            rawDeterministic: "Take 15 mg, no wait, make that 50 mg.",
            polishedCandidate: "Take 50 mg."
        )
        #expect(!res.triggered)
    }

    @Test("an unchanged number passes")
    func unchangedNumberPasses() {
        let res = TextPipeline.evaluateSemanticInvariant(rawDeterministic: "Take 15 mg today.", polishedCandidate: "Take 15 mg today.")
        #expect(!res.triggered)
    }

    @Test("a correction cue does not excuse an invented dollar amount")
    func correctionDoesNotExcuseInventedDollars() {
        let res = TextPipeline.evaluateSemanticInvariant(
            rawDeterministic: "Pay $45 tomorrow, no wait, Friday.",
            polishedCandidate: "Pay $450 Friday."
        )
        #expect(res.triggered)
        #expect(res.reason == "invented_protected_token")
    }

    @Test("a real dollar correction still passes")
    func realDollarCorrectionPasses() {
        let res = TextPipeline.evaluateSemanticInvariant(
            rawDeterministic: "Pay $45 today, no wait make that $50.",
            polishedCandidate: "Pay $50 today."
        )
        #expect(!res.triggered)
    }

    @Test("snippet placeholders must survive polish exactly once")
    func snippetTokensMustSurviveExactlyOnce() {
        let tokens = [TextPipeline.ShieldToken(token: "[[PF_SNIP_0]]", expansion: "jane@example.com")]
        #expect(TextPipeline.snippetTokensIntact(tokens, in: "Send to [[PF_SNIP_0]] and the price line."))
        #expect(!TextPipeline.snippetTokensIntact(tokens, in: "Send to the price line."), "dropped")
        #expect(!TextPipeline.snippetTokensIntact(tokens, in: "Send to [[PF_SNIP_0]] and [[PF_SNIP_0]]."), "duplicated")
        #expect(!TextPipeline.snippetTokensIntact(tokens, in: "Send to [[PF_SNIP_0]] and [[PF_SNIP_9]]."), "invented")
    }
}

@Suite("Round 2: orphan recording sweep")
struct OrphanRecordingTests {

    /// A 16 kHz mono PCM16 WAV. `finished: false` leaves the sizes at zero, as a crash does.
    static func wav(seconds: Double, finished: Bool) -> Data {
        let dataBytes = Int(seconds * 16_000) * 2
        func le32(_ v: Int) -> [UInt8] { withUnsafeBytes(of: UInt32(v).littleEndian, Array.init) }
        func le16(_ v: Int) -> [UInt8] { withUnsafeBytes(of: UInt16(v).littleEndian, Array.init) }
        var d = Data("RIFF".utf8)
        d.append(contentsOf: le32(finished ? 36 + dataBytes : 0))
        d.append(contentsOf: "WAVEfmt ".utf8)
        d.append(contentsOf: le32(16))
        d.append(contentsOf: le16(1))
        d.append(contentsOf: le16(1))
        d.append(contentsOf: le32(16_000))
        d.append(contentsOf: le32(32_000))
        d.append(contentsOf: le16(2))
        d.append(contentsOf: le16(16))
        d.append(contentsOf: "data".utf8)
        d.append(contentsOf: le32(finished ? dataBytes : 0))
        d += Data(repeating: 0x11, count: dataBytes)
        return d
    }

    static func age(_ url: URL, by seconds: TimeInterval) throws {
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-seconds)], ofItemAtPath: url.path)
    }

    @Test("A crash-interrupted recording is repaired and added to History for Retry, not deleted")
    func interruptedRecordingIsAdopted() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-orphan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try FlowDatabase(rootDirectory: tmpDir)
        let dir = db.recordingsDirectory
        let crashed = dir.appendingPathComponent("ABCD-1234.wav")
        let referenced = dir.appendingPathComponent("kept.wav")
        let fresh = dir.appendingPathComponent("fresh.wav")
        try Self.wav(seconds: 3, finished: false).write(to: crashed)
        try Self.wav(seconds: 1, finished: true).write(to: referenced)
        try Self.wav(seconds: 1, finished: false).write(to: fresh)
        try Self.age(crashed, by: 3600)
        try Self.age(referenced, by: 3600)
        try db.upsertHistory(HistoryItem(id: "row-kept", source: .iPhoneKeyboard, state: .delivered, audioRelPath: "kept.wav"))

        try db.runRetentionSweep()

        #expect(FileManager.default.fileExists(atPath: crashed.path))
        #expect(FileManager.default.fileExists(atPath: referenced.path))
        #expect(FileManager.default.fileExists(atPath: fresh.path), "a recent file may be a capture still in progress")
        let item = try #require(db.historyItem(id: "abcd-1234"))
        #expect(item.state == .failedRetryable)
        #expect(item.errorCode == "interrupted")
        #expect(item.audioRelPath == "ABCD-1234.wav")
        #expect(item.durationMS == 3000)
        #expect(db.historyItem(id: "fresh") == nil)
        // The header now describes the audio that is really there.
        #expect(WAVRepair.repairIfUnfinished(crashed) == .init(durationMS: 3000, dataBytes: 96_000, repaired: false))

        // A second launch adds nothing new.
        try db.runRetentionSweep()
        #expect(db.listHistory(limit: 100).filter { $0.errorCode == "interrupted" }.count == 1)
    }

    @Test("After an older database copy is put back, a recording found again never replaces its text or its deletion")
    func foundRecordingLosesToTheRealItem() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-orphan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let restored = try FlowDatabase(rootDirectory: root.appendingPathComponent("mac"))
        let phone = try FlowDatabase(rootDirectory: root.appendingPathComponent("phone"))
        let sync = EncryptedGistSync()
        let real = HistoryItem(id: "real", source: .macDictation, state: .delivered, rawText: "Bring the blue boxes.", deliveredText: "Bring the blue boxes.",
                               createdAt: Date().addingTimeInterval(-7200), updatedAt: Date().addingTimeInterval(-7190))
        try phone.upsertHistory(real)
        try phone.upsertHistory(HistoryItem(id: "gone", source: .macDictation, state: .delivered, rawText: "Old words."))
        try phone.softDeleteHistory(id: "gone")
        // Copying a recording back can also make the file look newer than the dictation.
        for id in ["real", "gone", "unknown"] {
            let file = restored.recordingsDirectory.appendingPathComponent("\(id).wav")
            try Self.wav(seconds: 2, finished: true).write(to: file)
            try Self.age(file, by: 3600)
        }
        #expect(restored.adoptOrphanRecordings(olderThan: Date()) == 3)

        let merged = EncryptedGistSync.merge(local: sync.exportLocalSnapshot(from: restored), remote: sync.exportLocalSnapshot(from: phone))
        for db in [restored, phone] {
            try db.importSnapshot(merged)
            #expect(db.historyItem(id: "real")?.deliveredText == "Bring the blue boxes.")
            #expect(!db.listHistory().contains { $0.id == "gone" })
            #expect(db.historyItem(id: "unknown")?.state == .failedRetryable)
        }
        #expect(restored.historyItem(id: "real")?.audioRelPath == "real.wav")
        // Its date is the dictation's again, not the file's, so nothing is left to send.
        #expect(EncryptedGistSync.merge(local: sync.exportLocalSnapshot(from: restored), remote: merged).contentEquals(merged))
    }

    @Test("An attempt that waits, runs or fails never replaces text or a deletion from the other device, however new it is")
    func attemptsNeverReplaceText() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-orphan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sync = EncryptedGistSync(), long = Date().addingTimeInterval(-7200)
        for attempt in [FlowRequestState.transcribing, .failedRetryable, .cancelled] {
            let restored = try FlowDatabase(rootDirectory: root.appendingPathComponent("mac-\(attempt.rawValue)"))
            let phone = try FlowDatabase(rootDirectory: root.appendingPathComponent("phone-\(attempt.rawValue)"))
            try phone.upsertHistory(HistoryItem(id: "real", source: .macDictation, state: .delivered, deliveredText: "Bring the blue boxes.", createdAt: long, updatedAt: long))
            try phone.upsertHistory(HistoryItem(id: "gone", source: .macDictation, state: .delivered, updatedAt: long, deletedAt: long))
            // One that failed on both sides is still decided by time.
            try phone.upsertHistory(HistoryItem(id: "both", source: .macDictation, state: .failedRetryable, errorCode: "old", updatedAt: long))
            for id in ["real", "gone", "both"] { try restored.upsertHistory(HistoryItem(id: id, source: .macDictation, state: attempt, audioRelPath: "\(id).wav", errorCode: "new")) }
            let (a, b) = (sync.exportLocalSnapshot(from: restored), sync.exportLocalSnapshot(from: phone))
            for merged in [EncryptedGistSync.merge(local: a, remote: b), EncryptedGistSync.merge(local: b, remote: a)] {
                for db in [restored, phone] {
                    try db.importSnapshot(merged)
                    #expect(db.historyItem(id: "real")?.deliveredText == "Bring the blue boxes.")
                    #expect(db.historyItem(id: "gone")?.deletedAt != nil)
                    #expect(db.historyItem(id: "both")?.errorCode == "new")
                }
            }
        }
    }

    @Test("Unusable orphans are kept for a week, then removed")
    func unusableOrphansKeptForAWeek() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-orphan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try FlowDatabase(rootDirectory: tmpDir)
        let dir = db.recordingsDirectory
        let recentJunk = dir.appendingPathComponent("recent.wav")
        let oldJunk = dir.appendingPathComponent("old.wav")
        let strayTap = dir.appendingPathComponent("tap.wav")
        for url in [recentJunk, oldJunk] { try Data("RIFFdemo".utf8).write(to: url) }
        try Self.wav(seconds: 0.2, finished: true).write(to: strayTap)
        try Self.age(recentJunk, by: 3600)
        try Self.age(strayTap, by: 3600)
        try Self.age(oldJunk, by: 8 * 86400)

        try db.runRetentionSweep()

        #expect(FileManager.default.fileExists(atPath: recentJunk.path))
        #expect(FileManager.default.fileExists(atPath: strayTap.path))
        #expect(!FileManager.default.fileExists(atPath: oldJunk.path))
        #expect(db.listHistory(limit: 100).isEmpty, "unreadable files and stray taps are not shown as dictations")
    }

    @Test("WAV repair leaves finished files and trailing chunks alone")
    func repairLeavesGoodFilesAlone() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-wav-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let good = tmpDir.appendingPathComponent("good.wav")
        let original = Self.wav(seconds: 1, finished: true)
        try original.write(to: good)
        #expect(WAVRepair.repairIfUnfinished(good)?.repaired == false)
        #expect(try Data(contentsOf: good) == original)

        let tagged = tmpDir.appendingPathComponent("tagged.wav")
        var withList = original + Data("LIST".utf8) + Data([4, 0, 0, 0]) + Data("INFO".utf8)
        withList.replaceSubrange(4..<8, with: withUnsafeBytes(of: UInt32(withList.count - 8).littleEndian, Array.init))
        try withList.write(to: tagged)
        #expect(WAVRepair.repairIfUnfinished(tagged) == .init(durationMS: 1000, dataBytes: 32_000, repaired: false))
        #expect(try Data(contentsOf: tagged) == withList)

        let notWav = tmpDir.appendingPathComponent("junk.wav")
        try Data(repeating: 0, count: 100).write(to: notWav)
        #expect(WAVRepair.repairIfUnfinished(notWav) == nil)
    }
}

@Suite("SQLite write-ahead log")
struct WALCheckpointTests {
    @Test("After the launch sweep, a copy of the main database file alone holds every row")
    func mainFileIsCompleteAfterSweep() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-wal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try FlowDatabase(rootDirectory: tmpDir)
        for i in 0..<20 {
            try db.upsertHistory(HistoryItem(id: "row-\(i)", source: .macDictation, state: .delivered, rawText: "hello \(i)"))
        }
        try db.runRetentionSweep()

        // Copy only personal-flow.db, as a plain file backup would, and open the copy.
        let copyDir = tmpDir.appendingPathComponent("copy")
        try FileManager.default.createDirectory(at: copyDir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: db.databaseURL, to: copyDir.appendingPathComponent("personal-flow.db"))
        let copy = try FlowDatabase(rootDirectory: copyDir)
        #expect(copy.listHistory(limit: 100).count == 20)
    }

    @Test("Quitting empties the write-ahead log")
    func truncateEmptiesWAL() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("pf-wal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let db = try FlowDatabase(rootDirectory: tmpDir)
        try db.upsertHistory(HistoryItem(id: "one", source: .macDictation, state: .delivered, rawText: "hello"))
        #expect(db.checkpointWAL(truncate: true))
        let wal = (try? FileManager.default.attributesOfItem(atPath: db.databaseURL.path + "-wal")[.size] as? NSNumber)?.intValue ?? 0
        #expect(wal == 0)
    }
}

@Suite("Round 2 follow-ups")
struct Round2FollowUpTests {
    @Test("Number guard catches decimal, sign and glued-unit changes")
    func numericVariants() {
        #expect(TextPipeline.evaluateSemanticInvariant(rawDeterministic: "um take .5 mg today", polishedCandidate: "Take 5 mg today.").triggered)
        #expect(TextPipeline.evaluateSemanticInvariant(rawDeterministic: "it was -15 degrees", polishedCandidate: "It was 15 degrees.").triggered)
        #expect(TextPipeline.evaluateSemanticInvariant(rawDeterministic: "take 15mg daily", polishedCandidate: "Take 50mg daily.").triggered)
    }

    @Test("Formatting-only number changes pass")
    func formattingPasses() {
        #expect(!TextPipeline.evaluateSemanticInvariant(rawDeterministic: "it costs $1,000 total", polishedCandidate: "It costs $1000 total.").triggered)
        let raw = "groceries first milk second eggs third bread"
        let listed = "Groceries:\n1. Milk\n2. Eggs\n3. Bread"
        #expect(!TextPipeline.evaluateSemanticInvariant(rawDeterministic: raw, polishedCandidate: listed).triggered)
    }
}
