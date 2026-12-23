import AVFoundation
import PersonalFlowContracts
import Testing
@testable import AppCore

@MainActor
@Suite("Phone meetings")
struct MeetingRecordingTests {
    private func withRoot(_ body: (URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("pf-meeting-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }

    private func record(_ seconds: Double, to url: URL) throws -> CapturedAudio {
        let writer = try RecordingWriter(url: url)
        let format = try #require(DictationAudioFormat.processingFormat())
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(seconds * 16_000)))
        buffer.frameLength = buffer.frameCapacity
        for frame in 0..<Int(buffer.frameLength) { buffer.int16ChannelData![0][frame] = Int16(frame % 1_000) }
        writer.append(buffer)
        return writer.close()
    }

    /// Two finished parts of 2 seconds and an open one that a crash left unreadable.
    private func crashedMeeting(root: URL) throws -> MeetingRecording {
        let meeting = try MeetingRecording(title: "Standup", root: root)
        var url = meeting.newPartURL()
        try meeting.beginPart(url, at: 0)
        for _ in 0..<2 {
            let audio = try record(2, to: url)
            url = meeting.newPartURL()
            try meeting.finishPart(audio, next: url)
        }
        try Data(repeating: 7, count: 64_000).write(to: url)
        return try #require(MeetingRecording.unfinished(in: root).first)
    }

    private func asideCount(_ root: URL, _ meeting: MeetingRecording) -> Int {
        let folder = root.appendingPathComponent("Unreadable Meeting Audio/\(meeting.id.uuidString)")
        return (try? FileManager.default.contentsOfDirectory(atPath: folder.path).count) ?? 0
    }

    private let refusal = CloudError(code: "bad_request", message: "Refused", retryable: false)

    @Test("One unreadable part is set aside and the good parts are saved")
    func badPart() async throws {
        try await withRoot { root in
            let meeting = try crashedMeeting(root: root)
            let unreadable = try await meeting.transcribe { url in
                guard (try? AVAudioFile(forReading: url)) != nil else { throw refusal }
                return "words"
            }
            #expect(unreadable == 1)
            #expect(meeting.journal.record.segments.map(\.start) == [0, 2])
            #expect(meeting.journal.record.segments.map(\.end) == [2, 4])
            #expect(meeting.journal.chunks.isEmpty && meeting.journal.activeFile == nil)
            #expect(asideCount(root, meeting) == 1)
            try meeting.remove()
            #expect(MeetingRecording.unfinished(in: root).isEmpty)
            #expect(asideCount(root, meeting) == 1)
        }
    }

    @Test("A provider that hears silence in a broken file does not delete it")
    func brokenFileIsNotSilence() async throws {
        try await withRoot { root in
            let meeting = try crashedMeeting(root: root)
            #expect(try await meeting.transcribe { _ in "" } == 1)
            #expect(asideCount(root, meeting) == 1)
            #expect(meeting.journal.record.segments.isEmpty)
        }
    }

    @Test("No connection or wrong settings keep every part for another try")
    func outsideProblemsKeepEverything() async throws {
        try await withRoot { root in
            let meeting = try crashedMeeting(root: root)
            let offline = CloudError(code: "network_unreachable", message: "Offline", retryable: true)
            await #expect(throws: offline) { try await meeting.transcribe { _ in throw offline } }
            await #expect(throws: refusal) { try await meeting.transcribe { _ in throw refusal } }
            let kept = try #require(MeetingRecording.unfinished(in: root).first)
            #expect(kept.journal.chunks.count == 3)
            #expect(asideCount(root, meeting) == 0)
        }
    }

    @Test("Progress survives a failure partway")
    func partialProgress() async throws {
        try await withRoot { root in
            let meeting = try crashedMeeting(root: root)
            let offline = CloudError(code: "network_unreachable", message: "Offline", retryable: true)
            var calls = 0
            await #expect(throws: offline) {
                try await meeting.transcribe { _ in
                    calls += 1
                    if calls > 1 { throw offline }
                    return "first"
                }
            }
            let kept = try #require(MeetingRecording.unfinished(in: root).first)
            #expect(kept.journal.record.segments.map(\.text) == ["first"])
            #expect(kept.journal.chunks.count == 2)
        }
    }

    @Test("An unfinished meeting does not block a new one, and old recordings are still found")
    func meetingsAreSeparate() async throws {
        try await withRoot { root in
            let first = try crashedMeeting(root: root)
            let second = try MeetingRecording(title: "Next", root: root)
            try second.beginPart(second.newPartURL(), at: 0)

            let legacy = root.appendingPathComponent("MeetingCapture")
            try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
            let old = MeetingJournal(record: MeetingRecord(title: "Old", startedAt: .distantPast))
            try JSONEncoder().encode(old).write(to: legacy.appendingPathComponent("journal.json"))

            #expect(MeetingRecording.unfinished(in: root).map(\.journal.record.title) == ["Next", "Standup", "Old"])
            try second.remove()
            #expect(MeetingRecording.unfinished(in: root).map(\.id) == [first.id, old.record.id])
        }
    }

    @Test("Too short a part is dropped, and time comes from captured audio")
    func shortPart() async throws {
        try await withRoot { root in
            let meeting = try MeetingRecording(title: "Short", root: root)
            let url = meeting.newPartURL()
            try meeting.beginPart(url, at: 10)
            try meeting.finishPart(try record(0.1, to: url))
            #expect(meeting.journal.chunks.isEmpty)
            #expect(abs(meeting.journal.activeStart - 10.1) < 0.001)
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test("A meeting resumes after a call, but not after a pause the person chose")
    func interruptions() {
        #expect(MeetingPolicy.response(to: .interrupted, in: .recording) == .pause)
        #expect(MeetingPolicy.response(to: .interrupted, in: .paused) == .ignore)
        // iOS often leaves out its advice to resume, or never reports the end.
        for event in [MeetingPolicy.Event.interruptionEnded, .becameActive] {
            #expect(MeetingPolicy.response(to: event, in: .interrupted) == .resume)
            for state in [MeetingPolicy.State.idle, .recording, .paused] {
                #expect(MeetingPolicy.response(to: event, in: state) == .ignore)
            }
        }
        #expect(MeetingPolicy.response(to: .audioReset, in: .recording) == .restart)
        #expect(MeetingPolicy.response(to: .inputChanged, in: .recording) == .rebuildInput)
        #expect(MeetingPolicy.response(to: .inputChanged, in: .idle) == .ignore)
    }

    @Test("A recording that stops by itself is announced once, and the notice goes away when it no longer applies")
    func alerts() {
        #expect(MeetingPolicy.alert(from: .recording, to: .interrupted) == .recordingStopped)
        #expect(MeetingPolicy.alert(from: .interrupted, to: .interrupted) == .none)
        #expect(MeetingPolicy.alert(from: .interrupted, to: .recording) == .clear)
        #expect(MeetingPolicy.alert(from: .interrupted, to: .idle) == .clear)
        // The person's own Pause and Stop, and a restart that worked.
        #expect(MeetingPolicy.alert(from: .recording, to: .paused) == .none)
        #expect(MeetingPolicy.alert(from: .recording, to: .idle) == .none)
        #expect(MeetingPolicy.alert(from: .recording, to: .recording) == .none)
    }
}
