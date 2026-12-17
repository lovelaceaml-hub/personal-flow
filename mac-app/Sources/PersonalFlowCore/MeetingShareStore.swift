import Foundation
import Darwin

/// An explicitly shared, independent snapshot. The MCP process never opens the archive.
public struct SharedMeeting: Codable, Sendable, Identifiable {
    public let id: UUID
    public let title: String
    public let startedAt: Date
    public let transcript: String

    public init(id: UUID, title: String, startedAt: Date, transcript: String) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.transcript = transcript
    }
}

public struct MeetingShareStore: Sendable {
    private let directory: URL

    public init(profileID: UUID) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = support.appendingPathComponent("PersonalFlow/MeetingShares", isDirectory: true)
            .appendingPathComponent(profileID.uuidString, isDirectory: true)
    }

    // Internal fixture initializer. Production callers use the profile-scoped location.
    init(directory: URL) { self.directory = directory }

    private func file(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".json")
    }

    private func checkDirectory() throws {
        guard directory.standardizedFileURL.path == directory.resolvingSymlinksInPath().standardizedFileURL.path else {
            throw CocoaError(.fileReadNoPermission)
        }
    }

    public func grant(_ meeting: SharedMeeting) throws {
        try checkDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try checkDirectory()
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        var privateDirectory = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try privateDirectory.setResourceValues(values)
        let data = try JSONEncoder().encode(meeting)
        try data.write(to: file(meeting.id), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(meeting.id).path)
    }

    public func revoke(_ id: UUID) throws {
        try checkDirectory()
        let url = file(id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
    }

    public func read(_ id: UUID) throws -> SharedMeeting? {
        try checkDirectory()
        let fd = open(file(id).path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw CocoaError(.fileReadNoPermission)
        }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size <= 16 * 1024 * 1024 else { throw CocoaError(.fileReadCorruptFile) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        let data = try handle.readToEnd() ?? Data()
        let meeting = try JSONDecoder().decode(SharedMeeting.self, from: data)
        guard meeting.id == id else { throw CocoaError(.fileReadCorruptFile) }
        return meeting
    }

    public func sharedIDs() throws -> [UUID] {
        try checkDirectory()
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .compactMap { url -> UUID? in
                guard url.pathExtension == "json", let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
                return id
            }.sorted { $0.uuidString < $1.uuidString }
    }

    public func list() throws -> [SharedMeeting] {
        try sharedIDs().compactMap { try? read($0) }.sorted { $0.startedAt > $1.startedAt }
    }

    public func search(_ query: String) throws -> [SharedMeeting] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return [] }
        return try list().filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.transcript.localizedCaseInsensitiveContains(q)
        }
    }
}
