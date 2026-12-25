import CryptoKit
import Foundation

public struct SyncSnapshot: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var iphoneProfileExpiresAt: Date?
    public var vocabulary: [VocabEntry]
    public var snippets: [SnippetEntry]
    public var tones: [ToneProfile]
    /// Nil in a snapshot from an older version, which has no order.
    public var styleArrangements: [StyleArrangement]?
    public var appToneMappings: [AppToneMapping]
    public var transforms: [TransformSpec]
    public var notes: [QuickNote]
    public var recentHistory: [HistoryItem]

    public init(
        schemaVersion: Int = 1,
        exportedAt: Date = Date(),
        iphoneProfileExpiresAt: Date? = nil,
        vocabulary: [VocabEntry] = [],
        snippets: [SnippetEntry] = [],
        tones: [ToneProfile] = [],
        styleArrangements: [StyleArrangement]? = nil,
        appToneMappings: [AppToneMapping] = [],
        transforms: [TransformSpec] = [],
        notes: [QuickNote] = [],
        recentHistory: [HistoryItem] = []
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.iphoneProfileExpiresAt = iphoneProfileExpiresAt
        self.vocabulary = vocabulary
        self.snippets = snippets
        self.tones = tones
        self.styleArrangements = styleArrangements
        self.appToneMappings = appToneMappings
        self.transforms = transforms
        self.notes = notes
        self.recentHistory = recentHistory
    }

    /// Even the initial pairing snapshot and older vaults must not transfer local recording paths.
    fileprivate func withoutLocalAudio() -> SyncSnapshot {
        guard recentHistory.contains(where: { $0.audioRelPath != nil }) else { return self }
        var copy = self
        for index in copy.recentHistory.indices { copy.recentHistory[index].audioRelPath = nil }
        return copy
    }

    func withoutExpiredHistory(now: Date = Date()) -> SyncSnapshot {
        let cutoff = now.addingTimeInterval(-Double(FlowDatabase.historyRetentionDays) * 86400)
        var copy = self
        copy.recentHistory.removeAll { item in
            if let deleted = item.deletedAt { return deleted < cutoff }
            return !item.pinned && item.createdAt < cutoff
        }
        return copy
    }

    func contentEquals(_ other: SyncSnapshot?) -> Bool {
        guard let other,
              let local = try? ContractCoding.encoder.encode(sortedContent()),
              let remote = try? ContractCoding.encoder.encode(other.sortedContent()) else { return false }
        return local == remote
    }

    private func sortedContent() -> SyncSnapshot {
        var copy = self
        copy.exportedAt = .distantPast
        copy.vocabulary.sort { $0.id < $1.id }
        copy.snippets.sort { $0.id < $1.id }
        copy.tones.sort { $0.id < $1.id }
        copy.styleArrangements?.sort { $0.id < $1.id }
        copy.appToneMappings.sort { $0.bundleID < $1.bundleID }
        copy.transforms.sort { $0.id < $1.id }
        copy.notes.sort { $0.id < $1.id }
        copy.recentHistory.sort { $0.id < $1.id }
        return copy
    }
}

public struct EncryptedVaultEnvelope: Codable, Sendable, Equatable {
    public let v: Int
    public let alg: String
    public let ct: String

    public init(v: Int = 1, alg: String = "AES-256-GCM", ct: String) {
        self.v = v
        self.alg = alg
        self.ct = ct
    }
}

public enum SyncError: Error, LocalizedError, Sendable {
    case missingConfig
    case invalidAESKey
    case incompleteVault
    case decryptionFailed
    case unsupportedSchema(Int)
    case githubError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .missingConfig: return "Sync is not set up yet."
        case .invalidAESKey: return "The saved sync key is not valid. Set up this device from your Mac again."
        case .unsupportedSchema: return "Your other device has a newer Personal Flow. Update this one to sync."
        case .incompleteVault: return "Your synced data could not be read completely. Nothing was changed."
        case .decryptionFailed: return "Your synced data could not be unlocked. Set up this device from your Mac again."
        case .githubError(let code, _):
            switch code {
            case 401: return "GitHub did not accept the sync token. Add a new one in Settings on your Mac."
            case 404: return "Your synced data was not found on GitHub. Check sync in Settings on your Mac."
            default: return "GitHub could not sync right now (\(code)). Try again later."
            }
        }
    }
}

public final class EncryptedGistSync: Sendable {
    public static let vaultFilename = "personal-flow-vault.json"
    static let liveHistoryLimit = 200
    private let transport: CloudHTTPTransport

    public init(transport: CloudHTTPTransport = URLSessionCloudTransport()) {
        self.transport = transport
    }

    public static func generateAESKeyBase64() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
    }

    static func encrypt(_ snapshot: SyncSnapshot, keyBase64: String) throws -> Data {
        guard let keyData = Data(base64Encoded: keyBase64), keyData.count == 32 else {
            throw SyncError.invalidAESKey
        }
        let key = SymmetricKey(data: keyData)
        let plain = try ContractCoding.encoder.encode(snapshot.withoutLocalAudio())
        let sealed = try AES.GCM.seal(plain, using: key)
        guard let combined = sealed.combined else {
            throw SyncError.decryptionFailed
        }
        let envelope = EncryptedVaultEnvelope(ct: combined.base64EncodedString())
        return try JSONEncoder().encode(envelope)
    }

    static func decrypt(_ data: Data, keyBase64: String) throws -> SyncSnapshot {
        guard let keyData = Data(base64Encoded: keyBase64), keyData.count == 32 else {
            throw SyncError.invalidAESKey
        }
        let key = SymmetricKey(data: keyData)
        let envelope = try JSONDecoder().decode(EncryptedVaultEnvelope.self, from: data)
        guard let combined = Data(base64Encoded: envelope.ct) else {
            throw SyncError.decryptionFailed
        }
        let plain: Data
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            plain = try AES.GCM.open(box, using: key)
        } catch {
            throw SyncError.decryptionFailed
        }
        // Read the version by itself first: a newer vault may not decode here, and "wrong key" would mislead.
        struct Version: Decodable { let schemaVersion: Int }
        if let version = try? ContractCoding.decoder.decode(Version.self, from: plain).schemaVersion,
           version > SyncSnapshot().schemaVersion {
            throw SyncError.unsupportedSchema(version)
        }
        guard let snapshot = try? ContractCoding.decoder.decode(SyncSnapshot.self, from: plain) else {
            throw SyncError.incompleteVault
        }
        return snapshot.withoutLocalAudio()
    }

    public func createSecretGist(token: String, initialSnapshot: SyncSnapshot, keyBase64: String) async throws -> String {
        let encrypted = try Self.encrypt(initialSnapshot, keyBase64: keyBase64)
        guard let contentStr = String(data: encrypted, encoding: .utf8) else {
            throw SyncError.decryptionFailed
        }
        struct CreatePayload: Encodable {
            struct FileContent: Encodable { let content: String }
            let description: String
            let `public`: Bool
            let files: [String: FileContent]
        }
        let payload = CreatePayload(
            description: "Personal Flow Encrypted Vault",
            public: false,
            files: [Self.vaultFilename: .init(content: contentStr)]
        )

        var req = URLRequest(url: URL(string: "https://api.github.com/gists")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(payload)

        let resp = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw SyncError.githubError(resp.statusCode, String(data: resp.data, encoding: .utf8) ?? "")
        }
        struct GistResp: Decodable { let id: String }
        return try JSONDecoder().decode(GistResp.self, from: resp.data).id
    }

    @discardableResult
    public func syncNow(database: FlowDatabase, config: CloudConfig) async throws -> SyncSnapshot {
        guard config.hasSyncConfig else { throw SyncError.missingConfig }

        let remote = try await fetchRemote(gistID: config.gistID, token: config.githubToken, keyBase64: config.gistAESKeyBase64)
        // History past its retention is left out both ways. Otherwise the vault hands back every row
        // that a device just cleaned up.
        try database.importSnapshot(remote.withoutExpiredHistory())
        // An item deleted on the other device takes its recording here with it now, not at the next launch.
        if database.hasAudioOfDeletedHistory { try? database.runRetentionSweep() }
        // Anything saved from here on may be missing in this sync.
        let began = Date()
        let latest = Self.merge(local: exportLocalSnapshot(from: database), remote: remote).withoutExpiredHistory()
        if !latest.contentEquals(remote) {
            try await pushRemote(latest, gistID: config.gistID, token: config.githubToken, keyBase64: config.gistAESKeyBase64)
        }
        try? database.setSettings(["last_sync_at": ISO8601DateFormatter().string(from: began)])
        return latest
    }

    // MARK: - Deterministic LWW + Tombstone Merge

    static func merge(local: SyncSnapshot, remote: SyncSnapshot?) -> SyncSnapshot {
        guard let remote else { return local }
        return SyncSnapshot(
            schemaVersion: max(local.schemaVersion, remote.schemaVersion),
            exportedAt: Date(),
            iphoneProfileExpiresAt: [local.iphoneProfileExpiresAt, remote.iphoneProfileExpiresAt].compactMap { $0 }.max(),
            vocabulary: mergeByID(local.vocabulary, remote.vocabulary, id: \.id, updatedAt: \.updatedAt),
            snippets: mergeByID(local.snippets, remote.snippets, id: \.id, updatedAt: \.updatedAt),
            tones: mergeStyles(local.tones, remote.tones),
            styleArrangements: local.styleArrangements == nil && remote.styleArrangements == nil ? nil
                : mergeByID(local.styleArrangements ?? [], remote.styleArrangements ?? [], id: \.id, updatedAt: \.updatedAt),
            appToneMappings: mergeByID(local.appToneMappings, remote.appToneMappings, id: \.bundleID, updatedAt: \.updatedAt),
            // The four built-in ones that earlier versions sent stay in the shared file for now. Dropping them here
            // while the other device still sends them would make the two rewrite the file in turn at every sync.
            transforms: mergeByID(local.transforms, remote.transforms, id: \.id, updatedAt: \.updatedAt),
            notes: mergeByID(local.notes, remote.notes, id: \.id, updatedAt: \.updatedAt),
            recentHistory: cappedHistory(mergeHistory(local.recentHistory, remote.recentHistory))
        )
    }

    private static func mergeHistory(_ a: [HistoryItem], _ b: [HistoryItem]) -> [HistoryItem] {
        Array(Dictionary(a.map { ($0.id, $0) } + b.map { ($0.id, $0) }, uniquingKeysWith: { mine, other in other.replaces(mine) ? other : mine }).values)
    }

    /// The newest live rows, and every deletion marker. A marker holds no words, and dropping one
    /// leaves the deleted text on the other device.
    private static func cappedHistory(_ items: [HistoryItem]) -> [HistoryItem] {
        items.filter { $0.deletedAt != nil }
            + items.filter { $0.deletedAt == nil }.sorted { $0.createdAt > $1.createdAt }.prefix(liveHistoryLimit)
    }

    /// The newest wins, but an older version leaves out fields it does not know. Those come from the other copy.
    private static func mergeStyles(_ a: [ToneProfile], _ b: [ToneProfile]) -> [ToneProfile] {
        let local = Dictionary(a.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let remote = Dictionary(b.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return mergeByID(a, b, id: \.id, updatedAt: \.updatedAt).map { $0.filled(from: local[$0.id]).filled(from: remote[$0.id]) }
    }

    private static func mergeByID<T>(
        _ a: [T],
        _ b: [T],
        id: KeyPath<T, String>,
        updatedAt: KeyPath<T, Date>
    ) -> [T] {
        var map: [String: T] = [:]
        for item in a { map[item[keyPath: id]] = item }
        for item in b {
            let key = item[keyPath: id]
            if let existing = map[key] {
                if item[keyPath: updatedAt] > existing[keyPath: updatedAt] {
                    map[key] = item
                }
            } else {
                map[key] = item
            }
        }
        return Array(map.values)
    }

    // MARK: - Helpers

    private func fetchRemote(gistID: String, token: String, keyBase64: String) async throws -> SyncSnapshot {
        var req = URLRequest(url: URL(string: "https://api.github.com/gists/\(gistID)")!)
        req.httpMethod = "GET"
        req.timeoutInterval = 20
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        let resp = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw SyncError.githubError(resp.statusCode, String(data: resp.data, encoding: .utf8) ?? "")
        }

        struct GistGet: Decodable {
            struct FileItem: Decodable {
                let content: String?
                let truncated: Bool?
                let raw_url: String?
            }
            let files: [String: FileItem]
        }
        let decoded = try JSONDecoder().decode(GistGet.self, from: resp.data)
        guard let file = decoded.files[Self.vaultFilename] else { throw SyncError.incompleteVault }
        let data: Data
        if file.truncated == true {
            // GitHub cuts a file off at 1 MB here and gives a separate address for all of it.
            guard let raw = file.raw_url.flatMap(URL.init(string:)), raw.scheme == "https",
                  raw.host() == "gist.githubusercontent.com" else { throw SyncError.incompleteVault }
            let full = try await transport.send(URLRequest(url: raw, timeoutInterval: 30))
            guard (200..<300).contains(full.statusCode) else { throw SyncError.githubError(full.statusCode, "") }
            data = full.data
        } else {
            data = Data((file.content ?? "").utf8)
        }
        guard data.contains(where: { $0 > 0x20 }) else { throw SyncError.incompleteVault }
        return try Self.decrypt(data, keyBase64: keyBase64)
    }

    private func pushRemote(_ snapshot: SyncSnapshot, gistID: String, token: String, keyBase64: String) async throws {
        let encrypted = try Self.encrypt(snapshot, keyBase64: keyBase64)
        guard let contentStr = String(data: encrypted, encoding: .utf8) else {
            throw SyncError.decryptionFailed
        }
        struct PatchPayload: Encodable {
            struct FileContent: Encodable { let content: String }
            let files: [String: FileContent]
        }
        var req = URLRequest(url: URL(string: "https://api.github.com/gists/\(gistID)")!)
        req.httpMethod = "PATCH"
        req.timeoutInterval = 20
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONEncoder().encode(PatchPayload(files: [Self.vaultFilename: .init(content: contentStr)]))

        let resp = try await transport.send(req)
        guard (200..<300).contains(resp.statusCode) else {
            throw SyncError.githubError(resp.statusCode, String(data: resp.data, encoding: .utf8) ?? "")
        }
    }

    public func exportLocalSnapshot(from db: FlowDatabase) -> SyncSnapshot {
        let arrangements = db.listStyleArrangements()
        let expiresISO = db.getSetting("iphone_profile_expires_at")
        let expiresDate = expiresISO.flatMap { ISO8601DateFormatter().date(from: $0) }
        // Words that arrive while a recording waits for its delete stay here.
        let leaving = db.pendingDeleteIDs()
        return SyncSnapshot(
            exportedAt: Date(),
            iphoneProfileExpiresAt: expiresDate,
            vocabulary: db.listVocabulary(includeDeleted: true),
            snippets: db.listSnippets(includeDeleted: true),
            // Every version has its own built-in styles. Sending an untouched one would change an older version's text.
            tones: db.listTones(includeDeleted: true).filter { !$0.isAsShipped && !ToneProfile.differing.contains($0.id) }.map {
                var style = $0
                (style.position, style.isHidden) = (nil, nil)
                return style
            },
            styleArrangements: arrangements.isEmpty ? nil : arrangements,
            appToneMappings: db.listAppToneMappings(includeDeleted: true),
            // The four that every version until now put there itself say nothing. What a person wrote, changed or
            // removed is still sent, for a device that has not yet turned it into a style.
            transforms: db.listTransforms(includeDeleted: true).filter { !$0.isUntouchedBuiltIn },
            notes: db.listNotes(includeDeleted: true),
            recentHistory: db.listHistory(limit: Self.liveHistoryLimit).filter { !leaving.contains($0.id) } + db.listDeletedHistory()
        ).withoutLocalAudio()
    }
}

extension HistoryItem {
    /// Whether this copy of the same dictation counts more than the other. The newer one does, but an attempt that is
    /// waiting, running or failed never replaces text or a deletion.
    func replaces(_ other: HistoryItem) -> Bool {
        func isSettled(_ item: HistoryItem) -> Bool { item.deletedAt != nil || FlowRequestState.finished.contains(item.state) }
        return isSettled(self) == isSettled(other) ? updatedAt > other.updatedAt : isSettled(self)
    }
}
