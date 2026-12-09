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

    /// Remove the capture copy only when the database owns a different existing file.
    public func removeCaptureCopy(_ requestID: UUID, persistedAt destination: URL) {
        let source = url(for: requestID)
        guard let originalID = try? source.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject,
              let persistedID = try? destination.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject,
              !originalID.isEqual(persistedID) else { return }
        delete(requestID)
    }
}
