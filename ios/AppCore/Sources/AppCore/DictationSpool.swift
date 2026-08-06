import Foundation
import PersonalFlowContracts

/// Recordings that have been captured but not yet answered by the Mac.
///
/// `docs/CONTRACTS.md` promises: *"Recorded audio stays on disk (saved before POST), so no
/// dictation is ever lost."* The Mac app has always honoured that. The Phase 2 web page
/// could not — it held the recording in memory and `docs/DEFERRED.md` says so. On the
/// phone there is no excuse: the audio is written to disk before the request is built, and
/// the request that describes it is written beside it, so a dictation survives the upload
/// failing, the network dropping, the app being killed mid-upload, and the phone rebooting.
///
/// Retries reuse the same `request_id`, which is what makes `/api/dictate`'s idempotency
/// return the original dictation rather than creating a second one in his history.
public struct SpooledDictation: Codable, Sendable, Equatable {
    public var request: DictateRequest
    public var attempts: Int
    public var lastErrorCode: String?
    public var lastAttemptAt: Date?

    public init(request: DictateRequest, attempts: Int = 0, lastErrorCode: String? = nil, lastAttemptAt: Date? = nil) {
        self.request = request
        self.attempts = attempts
        self.lastErrorCode = lastErrorCode
        self.lastAttemptAt = lastAttemptAt
    }

    enum CodingKeys: String, CodingKey {
        case request
        case attempts
        case lastErrorCode = "last_error_code"
        case lastAttemptAt = "last_attempt_at"
    }
}

public final class DictationSpool: @unchecked Sendable {

    public enum SpoolError: Error, Equatable {
        case audioMissing(UUID)
    }

    /// Recordings older than this are dropped on the next sweep. Long enough that a week
    /// away from the Mac does not lose anything; short enough that a permanently broken
    /// upload cannot fill the phone silently.
    public static let maximumAge: TimeInterval = 14 * 24 * 60 * 60

    private let directory: URL
    private let lock = NSLock()

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// The app's own container, not the App Group: only the app records and only the app
    /// uploads. The keyboard has no reason to see raw audio, and the narrower the sharing
    /// the smaller the blast radius of anything that reads that container.
    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PersonalFlow/spool", isDirectory: true)
    }

    public var audioDirectory: URL { directory }

    public func audioURL(for requestID: UUID) -> URL {
        directory.appendingPathComponent("\(requestID.uuidString.lowercased()).wav", isDirectory: false)
    }

    private func recordURL(for requestID: UUID) -> URL {
        directory.appendingPathComponent("\(requestID.uuidString.lowercased()).json", isDirectory: false)
    }

    /// Record the dictation. The audio file must already exist — writing the description of
    /// a recording that is not on disk would be exactly the lie this type exists to prevent.
    @discardableResult
    public func enqueue(_ request: DictateRequest) throws -> SpooledDictation {
        let audio = audioURL(for: request.requestID)
        guard FileManager.default.fileExists(atPath: audio.path),
              (try? audio.resourceValues(forKeys: [.fileSizeKey]).fileSize).map({ $0 > 0 }) == true
        else { throw SpoolError.audioMissing(request.requestID) }

        let entry = SpooledDictation(request: request)
        lock.lock(); defer { lock.unlock() }
        try AppGroupIO.writeAtomically(try ContractCoding.encoder.encode(entry), to: recordURL(for: request.requestID))
        return entry
    }

    public func entry(for requestID: UUID) -> SpooledDictation? {
        lock.lock(); defer { lock.unlock() }
        return read(recordURL(for: requestID))
    }

    private func read(_ url: URL) -> SpooledDictation? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? ContractCoding.decoder.decode(SpooledDictation.self, from: data)
    }

    /// Everything still waiting, oldest first — a queue, so his dictations come back in the
    /// order he said them.
    public func pending() -> [SpooledDictation] {
        lock.lock(); defer { lock.unlock() }
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { $0.pathExtension == "json" }
            .compactMap(read)
            .sorted { $0.request.createdAt < $1.request.createdAt }
    }

    public func recordAttempt(_ requestID: UUID, errorCode: String?, at now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard var entry = read(recordURL(for: requestID)) else { return }
        entry.attempts += 1
        entry.lastErrorCode = errorCode
        entry.lastAttemptAt = now
        try? AppGroupIO.writeAtomically(try ContractCoding.encoder.encode(entry), to: recordURL(for: requestID))
    }

    /// Delivered — drop the audio and the record together.
    public func complete(_ requestID: UUID) {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: recordURL(for: requestID))
        try? FileManager.default.removeItem(at: audioURL(for: requestID))
    }

    /// Removes entries past `maximumAge`, and any orphan on either side (audio whose record
    /// is gone, a record whose audio is gone). An orphan cannot be retried and cannot be
    /// shown, so keeping it would only ever mean a file quietly consuming space forever.
    @discardableResult
    public func sweep(now: Date = Date()) -> Int {
        var removed = 0
        for entry in pending() where now.timeIntervalSince(entry.request.createdAt) > Self.maximumAge {
            complete(entry.request.requestID)
            removed += 1
        }
        lock.lock(); defer { lock.unlock() }
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for url in urls {
            let peer: URL
            switch url.pathExtension {
            case "json": peer = url.deletingPathExtension().appendingPathExtension("wav")
            case "wav": peer = url.deletingPathExtension().appendingPathExtension("json")
            default: continue
            }
            if !FileManager.default.fileExists(atPath: peer.path) {
                try? FileManager.default.removeItem(at: url)
                removed += 1
            }
        }
        return removed
    }
}
