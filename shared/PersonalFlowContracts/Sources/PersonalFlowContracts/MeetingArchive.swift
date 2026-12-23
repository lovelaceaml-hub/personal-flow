import Foundation
import Darwin

public struct MeetingSegment: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var start: TimeInterval
    public var end: TimeInterval
    public var speaker: String?
    public var text: String

    public init(id: UUID = UUID(), start: TimeInterval, end: TimeInterval, speaker: String? = nil, text: String) {
        self.id = id
        self.start = start
        self.end = end
        self.speaker = speaker
        self.text = text
    }
}

public struct MeetingInsight: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case decision, action, uncertainty }
    public var id: UUID
    public var kind: Kind
    public var text: String
    public var segmentIDs: [UUID]

    public init(id: UUID = UUID(), kind: Kind, text: String, segmentIDs: [UUID]) {
        self.id = id
        self.kind = kind
        self.text = text
        self.segmentIDs = segmentIDs
    }
}

public struct MeetingRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var startedAt: Date
    public var segments: [MeetingSegment]
    public var insights: [MeetingInsight]

    public init(id: UUID = UUID(), title: String, startedAt: Date = Date(), segments: [MeetingSegment] = [], insights: [MeetingInsight] = []) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.segments = segments
        self.insights = insights
    }
}

public struct MeetingHit: Sendable, Equatable {
    public var meetingID: UUID
    public var title: String
    public var segment: MeetingSegment
}

/// A separate local store. The caller supplies the private application support directory.
/// Nothing in this store participates in dictation history, dictionary sync or cloud backup.
public actor MeetingArchive {
    private let folder: URL
    private let files = FileManager.default

    public init(directory: URL, profileID: UUID) {
        folder = directory.resolvingSymlinksInPath().appendingPathComponent("MeetingArchive", isDirectory: true)
            .appendingPathComponent(profileID.uuidString, isDirectory: true)
    }

    /// The default profile is scoped by the signed-in OS user's application support directory.
    /// Explicit profile IDs can be used for additional local profiles.
    public static let defaultProfileID = UUID(uuidString: "AFD8B936-502C-4E50-AC29-9C5C0D4D6E80")!

    public static func defaultDirectory() -> URL {
        #if os(macOS)
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PersonalFlow", isDirectory: true)
        #else
        return FlowDatabase.defaultIOSRootDirectory()
        #endif
    }

    public static func local(profileID: UUID = defaultProfileID) -> MeetingArchive {
        MeetingArchive(directory: defaultDirectory(), profileID: profileID)
    }

    private func checkDirectory() throws {
        guard folder.standardizedFileURL.path == folder.resolvingSymlinksInPath().standardizedFileURL.path else {
            throw CocoaError(.fileReadNoPermission)
        }
    }

    private func prepare() throws {
        try checkDirectory()
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try checkDirectory()
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        var url = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private func path(_ id: UUID) -> URL {
        folder.appendingPathComponent(id.uuidString).appendingPathExtension("json")
    }

    public func save(_ record: MeetingRecord) throws {
        try prepare()
        let data = try JSONEncoder().encode(record)
        let destination = path(record.id)
        try data.write(to: destination, options: [.atomic, .completeFileProtectionUnlessOpen])
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
    }

    public func record(_ id: UUID) throws -> MeetingRecord? {
        try checkDirectory()
        let fd = open(path(id).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size <= 32 * 1024 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let record = try JSONDecoder().decode(MeetingRecord.self, from: handle.readToEnd() ?? Data())
        guard record.id == id else { throw CocoaError(.fileReadCorruptFile) }
        return record
    }

    public func records() throws -> [MeetingRecord] {
        try checkDirectory()
        guard files.fileExists(atPath: folder.path) else { return [] }
        // One damaged file must not hide every other meeting. It stays on disk.
        var failure: Error?
        let found = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).compactMap { url -> MeetingRecord? in
            guard url.pathExtension == "json",
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            do { return try record(id) } catch { failure = error; return nil }
        }
        if found.isEmpty, let failure { throw failure }
        return found.sorted { $0.startedAt > $1.startedAt }
    }

    public func delete(_ id: UUID) throws {
        try checkDirectory()
        let url = path(id)
        if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
    }

    public func search(_ query: String) throws -> [MeetingHit] {
        let terms = MeetingIntelligence.terms(query)
        guard !terms.isEmpty else { return [] }
        return try records().flatMap { record in
            record.segments.compactMap { segment in
                let words = MeetingIntelligence.terms(segment.text + " " + (segment.speaker ?? ""))
                guard !terms.isDisjoint(with: words) else { return nil }
                return MeetingHit(meetingID: record.id, title: record.title, segment: segment)
            }
        }
    }
}
