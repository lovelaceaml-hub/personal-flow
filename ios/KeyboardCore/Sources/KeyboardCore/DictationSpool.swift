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
    /// When an upload of THIS recording started and has not yet reported back.
    ///
    /// Phase 3B, additive and optional (an entry written before it decodes as `nil`). Two
    /// processes now share the keyboard's spool directory: the keyboard uploads once, the
    /// app retries. Without a claim, opening the app to watch a dictation land fires the
    /// app's retry sweep at the request already in flight — two POSTs for one `request_id`,
    /// racing on a `UNIQUE` column, and a spurious failure on the happy path.
    public var inFlightSince: Date?

    public init(
        request: DictateRequest, attempts: Int = 0, lastErrorCode: String? = nil,
        lastAttemptAt: Date? = nil, inFlightSince: Date? = nil
    ) {
        self.request = request
        self.attempts = attempts
        self.lastErrorCode = lastErrorCode
        self.lastAttemptAt = lastAttemptAt
        self.inFlightSince = inFlightSince
    }

    /// How long a claim is believed. It has to outlast the client's own request timeout
    /// (`DictateClient.timeout(forAudioSeconds:)`, up to ~6 minutes for a long recording)
    /// so a slow but healthy upload is not double-sent, and it has to expire, because the
    /// process holding the claim can be killed without ever clearing it.
    public static let claimLifetime: TimeInterval = 420

    public func isClaimed(now: Date = Date()) -> Bool {
        guard let inFlightSince else { return false }
        return now.timeIntervalSince(inFlightSince) < Self.claimLifetime
    }

    enum CodingKeys: String, CodingKey {
        case request
        case attempts
        case lastErrorCode = "last_error_code"
        case lastAttemptAt = "last_attempt_at"
        case inFlightSince = "in_flight_since"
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

    /// The **app's** spool: its own container, not the App Group.
    ///
    /// Phase 3B added a second one. The keyboard records and uploads too now, and its spool
    /// has to live in the shared container (`AppGroup.keyboardSpoolURL`) because the app is
    /// what retries. Keeping the app's own recordings out of the shared container still
    /// narrows the blast radius of anything that reads it, so both exist rather than one.
    ///
    /// **Two processes share the keyboard's directory.** The invariants that make that safe:
    /// a recording in progress is a `.wav` with no `.json`, so `sweep` leaves lone wavs
    /// alone for `orphanGrace`; and an upload in flight sets `inFlightSince`, which the
    /// other side honours via `SpooledDictation.isClaimed()`.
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

    /// Claim this recording before uploading it, so the other process draining the same
    /// directory leaves it alone until the claim expires.
    public func beginAttempt(_ requestID: UUID, at now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard var entry = read(recordURL(for: requestID)) else { return }
        entry.inFlightSince = now
        try? AppGroupIO.writeAtomically(try ContractCoding.encoder.encode(entry), to: recordURL(for: requestID))
    }

    public func recordAttempt(_ requestID: UUID, errorCode: String?, at now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        guard var entry = read(recordURL(for: requestID)) else { return }
        entry.attempts += 1
        entry.lastErrorCode = errorCode
        entry.lastAttemptAt = now
        // The attempt is over, however it ended. Releasing the claim here is what lets a
        // genuine retry happen immediately instead of waiting out the claim's lifetime.
        entry.inFlightSince = nil
        try? AppGroupIO.writeAtomically(try ContractCoding.encoder.encode(entry), to: recordURL(for: requestID))
    }

    /// Delivered — drop the audio and the record together.
    public func complete(_ requestID: UUID) {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.removeItem(at: recordURL(for: requestID))
        try? FileManager.default.removeItem(at: audioURL(for: requestID))
    }

    /// How long a lone `.wav` is left alone before it counts as an orphan.
    ///
    /// A recording IN PROGRESS is, by definition, a wav with no json — the keyboard opens
    /// the file at the start and writes the record at the end. Sweeping on the bare
    /// existence of a peer therefore deleted the file the keyboard was writing into, if the
    /// app happened to launch during those few minutes. This is longer than the recording
    /// cap, so an in-progress capture is never eligible. (Found by the Phase 3B review.)
    public static let orphanGrace: TimeInterval = 15 * 60

    /// Removes entries past `maximumAge`, and any orphan on either side (audio whose record
    /// is gone, a record whose audio is gone) that is older than `orphanGrace`. An orphan
    /// cannot be retried and cannot be shown, so keeping it would only ever mean a file
    /// quietly consuming space forever.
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
            guard !FileManager.default.fileExists(atPath: peer.path) else { continue }
            // Young enough to still be a recording in progress in the other process — the
            // keyboard writes the json only when it stops. Leave it; the next sweep gets it.
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            guard now.timeIntervalSince(modified) > Self.orphanGrace else { continue }
            try? FileManager.default.removeItem(at: url)
            removed += 1
        }
        return removed
    }
}
