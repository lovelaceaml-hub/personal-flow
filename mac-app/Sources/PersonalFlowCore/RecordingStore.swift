import Foundation

/// Where dictation audio lives on disk.
///
/// NOTHING is ever written into the git-tracked tree at runtime: the default root is
/// `~/.personal-flow`, overridable with `PF_DATA_DIR` (the same machine-concern env var the
/// daemon uses). The wav for a dictation is written and CLOSED here before the POST is
/// issued, which is the single reason a crashed daemon, a hung request, or a timeout can
/// never lose something Anthony said.
public struct RecordingStore: Sendable {
    public let root: URL

    /// - Parameter root: injected in tests; production uses `RecordingStore.default()`.
    public init(root: URL) {
        self.root = root
    }

    /// `$PF_DATA_DIR` if set, else `~/.personal-flow`.
    public static func defaultRoot(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment["PF_DATA_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(".personal-flow", isDirectory: true)
    }

    public static func `default`() -> RecordingStore {
        RecordingStore(root: defaultRoot())
    }

    public var recordingsDirectory: URL {
        root.appendingPathComponent("recordings", isDirectory: true)
    }

    public func url(for requestID: UUID) -> URL {
        recordingsDirectory.appendingPathComponent("\(requestID.uuidString).wav", isDirectory: false)
    }

    @discardableResult
    public func prepareDirectories() throws -> URL {
        try FileManager.default.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        return recordingsDirectory
    }

    public func exists(_ requestID: UUID) -> Bool {
        FileManager.default.fileExists(atPath: url(for: requestID).path)
    }

    public func size(of requestID: UUID) -> Int {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url(for: requestID).path)
        return (attributes?[.size] as? NSNumber)?.intValue ?? 0
    }

    public func read(_ requestID: UUID) throws -> Data {
        try Data(contentsOf: url(for: requestID))
    }

    /// Missing file is success — deleting something already gone is not a failure worth
    /// reporting to Anthony.
    public func delete(_ requestID: UUID) {
        try? FileManager.default.removeItem(at: url(for: requestID))
    }

    /// `failed_audio_ttl_hours` from settings: audio for a dictation that never succeeded is
    /// kept just long enough to retry, then swept. Returns how many files it removed.
    @discardableResult
    public func pruneOlderThan(hours: Double, now: Date = Date()) -> Int {
        let cutoff = now.addingTimeInterval(-hours * 3600)
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: recordingsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        var removed = 0
        for url in urls where url.pathExtension == "wav" {
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let modified, modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: url)
            removed += 1
        }
        return removed
    }
}
