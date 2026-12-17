import Foundation

/// A closed audio chunk retains its original position even if transcription is retried.
public struct MeetingAudioChunk: Codable, Equatable, Sendable {
    public enum Source: String, Codable, Sendable {
        case microphone
        case systemAudio

        public var displayName: String {
            switch self {
            case .microphone: "Microphone"
            case .systemAudio: "System audio"
            }
        }
    }

    public let url: URL
    public let source: Source
    public let start: TimeInterval
    public let duration: TimeInterval

    public init(url: URL, source: Source, start: TimeInterval, duration: TimeInterval) {
        self.url = url
        self.source = source
        self.start = max(0, start)
        self.duration = max(0, duration)
    }
}

/// Reconstructs closed chunks and interrupted WAVs without trusting paths in sidecars.
public struct MeetingRecoveryCatalog {
    public struct Entry: Equatable, Sendable {
        public let chunk: MeetingAudioChunk
        public let id: UUID
    }

    public struct Scan: Sendable {
        public let entries: [Entry]
        public let unreadable: [URL]
    }

    public static func chunkID(for url: URL) -> UUID? {
        let name = url.deletingPathExtension().lastPathComponent
        return UUID(uuidString: String(name.suffix(36)))
    }

    public static func scan(directory: URL, startedAt: Date,
                            duration: (URL) throws -> TimeInterval) throws -> Scan {
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
        var entries: [Entry] = []
        var unreadable: [URL] = []
        for entry in files where entry.pathExtension.lowercased() == "wav" {
            // Directory enumeration can canonicalize /var to /private/var. Keep the
            // caller's original path spelling for file identity and journal lookup.
            let url = directory.appendingPathComponent(entry.lastPathComponent, isDirectory: false)
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .isRegularFileKey, .isSymbolicLinkKey])
            guard values?.isRegularFile == true, values?.isSymbolicLink != true,
                  let id = chunkID(for: url) else {
                unreadable.append(url)
                continue
            }
            let source: MeetingAudioChunk.Source
            if url.lastPathComponent.hasPrefix("mic-") { source = .microphone }
            else if url.lastPathComponent.hasPrefix("system-") { source = .systemAudio }
            else { unreadable.append(url); continue }
            let sidecar = url.appendingPathExtension("json")
            let metadata = try? sidecar.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            let canRead = metadata?.isRegularFile == true && metadata?.isSymbolicLink == false
                && (metadata?.fileSize ?? .max) <= 16_384
            let saved = canRead ? (try? Data(contentsOf: sidecar)).flatMap {
                try? JSONDecoder().decode(MeetingAudioChunk.self, from: $0)
            } : nil
            if let saved, saved.url.isFileURL, saved.url.lastPathComponent == url.lastPathComponent,
               saved.url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
                 == directory.resolvingSymlinksInPath().standardizedFileURL.path,
               saved.source == source, saved.start.isFinite, saved.duration.isFinite, saved.duration > 0 {
                // Use the path discovered in this directory, never a path from metadata.
                let chunk = MeetingAudioChunk(url: url, source: source,
                                              start: saved.start, duration: saved.duration)
                entries.append(Entry(chunk: chunk, id: id))
            } else {
                guard let length = try? duration(url), length.isFinite, length > 0 else {
                    unreadable.append(url)
                    continue
                }
                let created = values?.creationDate ?? startedAt
                let chunk = MeetingAudioChunk(url: url, source: source,
                    start: created.timeIntervalSince(startedAt), duration: length)
                entries.append(Entry(chunk: chunk, id: id))
            }
        }
        return Scan(entries: entries.sorted {
            if $0.chunk.start == $1.chunk.start { return $0.id.uuidString < $1.id.uuidString }
            return $0.chunk.start < $1.chunk.start
        }, unreadable: unreadable.sorted { $0.path < $1.path })
    }
}
