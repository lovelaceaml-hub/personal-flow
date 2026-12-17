import XCTest
@testable import PersonalFlowCore

final class MeetingCaptureTimingTests: XCTestCase {
    func testChunkKeepsSourceAndClampsInvalidTimes() throws {
        let chunk = MeetingAudioChunk(url: URL(fileURLWithPath: "/fake.wav"), source: .systemAudio, start: -1, duration: 4)
        XCTAssertEqual(chunk.start, 0)
        XCTAssertEqual(chunk.duration, 4)
        XCTAssertEqual(chunk.source.displayName, "System audio")
        XCTAssertEqual(try JSONDecoder().decode(MeetingAudioChunk.self, from: JSONEncoder().encode(chunk)), chunk)
    }
}

extension MeetingCaptureTimingTests {
    func testRecoveryOrdersChunksAndReconstructsInterruptedAudio() throws {
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let mic = dir.appendingPathComponent("mic-\(UUID().uuidString).wav")
        let system = dir.appendingPathComponent("system-\(UUID().uuidString).wav")
        let corrupt = dir.appendingPathComponent("mic-\(UUID().uuidString).wav")
        for url in [mic, system, corrupt] { try Data([1]).write(to: url) }
        let chunk = MeetingAudioChunk(url: mic, source: .microphone, start: 0, duration: 20)
        try JSONEncoder().encode(chunk).write(to: mic.appendingPathExtension("json"))
        // A forged sidecar must never redirect recovery to another file.
        let forged = MeetingAudioChunk(url: mic, source: .systemAudio, start: 999, duration: 1)
        try JSONEncoder().encode(forged).write(to: system.appendingPathExtension("json"))
        let scan = try MeetingRecoveryCatalog.scan(directory: dir, startedAt: Date().addingTimeInterval(-100)) { url in
            if url == corrupt { throw CocoaError(.fileReadCorruptFile) }
            return 4
        }
        XCTAssertEqual(scan.entries.count, 2)
        XCTAssertEqual(scan.entries.first?.chunk.url, mic)
        XCTAssertEqual(scan.entries.last?.chunk.url, system)
        XCTAssertEqual(scan.entries.last?.chunk.duration, 4)
        XCTAssertEqual(scan.entries.last?.chunk.source, .systemAudio)
        XCTAssertEqual(scan.unreadable, [corrupt])
        XCTAssertEqual(scan.entries.first?.id, MeetingRecoveryCatalog.chunkID(for: mic))
    }

    func testRecoveryIgnoresSymbolicLinkMetadata() throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let audio = root.appendingPathComponent("mic-\(UUID().uuidString).wav")
        try Data([1]).write(to: audio)
        let external = root.appendingPathComponent("unexpected.json")
        let metadata = MeetingAudioChunk(url: audio, source: .microphone, start: 42, duration: 100)
        try JSONEncoder().encode(metadata).write(to: external)
        try FileManager.default.createSymbolicLink(at: audio.appendingPathExtension("json"),
                                                  withDestinationURL: external)
        let recovered = try MeetingRecoveryCatalog.scan(directory: root, startedAt: Date()) { _ in 5 }
        XCTAssertEqual(recovered.entries.first?.chunk.duration, 5)
        XCTAssertEqual(recovered.entries.first?.chunk.url, audio)
    }

    func testRecoveryRejectsSymbolicLinkAudio() throws {
        let dir = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let target = dir.appendingPathComponent("target")
        try Data([1]).write(to: target)
        let link = dir.appendingPathComponent("mic-\(UUID().uuidString).wav")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let scan = try MeetingRecoveryCatalog.scan(directory: dir, startedAt: Date()) { _ in 2 }
        XCTAssertTrue(scan.entries.isEmpty)
        XCTAssertEqual(scan.unreadable, [link])
    }
}
