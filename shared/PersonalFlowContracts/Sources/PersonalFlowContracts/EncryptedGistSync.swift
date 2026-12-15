import CryptoKit
import Foundation

public struct SyncSnapshot: Codable, Sendable, Equatable {
    public var schemaVersion: Int
    public var exportedAt: Date
    public var iphoneProfileExpiresAt: Date?
    public var vocabulary: [VocabEntry]
    public var snippets: [SnippetEntry]
    public var tones: [ToneProfile]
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

    public func contentEquals(_ other: SyncSnapshot?) -> Bool {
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
        case .missingConfig: return "GitHub Gist sync is not configured."
        case .invalidAESKey: return "Invalid AES-256 encryption key."
        case .unsupportedSchema(let version): return "This vault uses schema \(version). Update Personal Flow before syncing."
        case .incompleteVault: return "The encrypted vault is missing or incomplete. No changes were uploaded."
        case .decryptionFailed: return "Could not decrypt Gist vault (key mismatch or tampered data)."
        case .githubError(let code, let msg): return "GitHub Gist error (\(code)): \(msg)"
        }
    }
}

public final class EncryptedGistSync: Sendable {
    public static let vaultFilename = "personal-flow-vault.json"
    private let transport: CloudHTTPTransport

    public init(transport: CloudHTTPTransport = URLSessionCloudTransport()) {
        self.transport = transport
    }

    public static func generateAESKeyBase64() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0).base64EncodedString() }
    }

    public static func encrypt(_ snapshot: SyncSnapshot, keyBase64: String) throws -> Data {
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

    public static func decrypt(_ data: Data, keyBase64: String) throws -> SyncSnapshot {
        guard let keyData = Data(base64Encoded: keyBase64), keyData.count == 32 else {
            throw SyncError.invalidAESKey
        }
        let key = SymmetricKey(data: keyData)
        let envelope = try JSONDecoder().decode(EncryptedVaultEnvelope.self, from: data)
        guard let combined = Data(base64Encoded: envelope.ct) else {
            throw SyncError.decryptionFailed
        }
        do {
            let box = try AES.GCM.SealedBox(combined: combined)
            let plain = try AES.GCM.open(box, using: key)
            return try ContractCoding.decoder.decode(SyncSnapshot.self, from: plain).withoutLocalAudio()
        } catch {
            throw SyncError.decryptionFailed
        }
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
        guard remote.schemaVersion <= SyncSnapshot().schemaVersion else {
            throw SyncError.unsupportedSchema(remote.schemaVersion)
        }
        try importSnapshot(remote, database: database)
        let latest = Self.merge(local: exportLocalSnapshot(from: database), remote: remote)
        if !latest.contentEquals(remote) {
            try await pushRemote(latest, gistID: config.gistID, token: config.githubToken, keyBase64: config.gistAESKeyBase64)
        }
        try? database.setSettings(["last_sync_at": ISO8601DateFormatter().string(from: Date())])
        return latest
    }

    // MARK: - Deterministic LWW + Tombstone Merge

    public static func merge(local: SyncSnapshot, remote: SyncSnapshot?) -> SyncSnapshot {
        guard let remote else { return local }
        return SyncSnapshot(
            schemaVersion: max(local.schemaVersion, remote.schemaVersion),
            exportedAt: Date(),
            iphoneProfileExpiresAt: [local.iphoneProfileExpiresAt, remote.iphoneProfileExpiresAt].compactMap { $0 }.max(),
            vocabulary: mergeByID(local.vocabulary, remote.vocabulary, id: \.id, updatedAt: \.updatedAt),
            snippets: mergeByID(local.snippets, remote.snippets, id: \.id, updatedAt: \.updatedAt),
            tones: mergeByID(local.tones, remote.tones, id: \.id, updatedAt: \.updatedAt),
            appToneMappings: mergeByID(local.appToneMappings, remote.appToneMappings, id: \.bundleID, updatedAt: \.updatedAt),
            transforms: mergeByID(local.transforms, remote.transforms, id: \.id, updatedAt: \.updatedAt),
            notes: mergeByID(local.notes, remote.notes, id: \.id, updatedAt: \.updatedAt),
            recentHistory: Array(
                mergeByID(local.recentHistory, remote.recentHistory, id: \.id, updatedAt: \.updatedAt)
                    .sorted { $0.createdAt > $1.createdAt }
                    .prefix(200)
            )
        )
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
            }
            let files: [String: FileItem]
        }
        let decoded = try JSONDecoder().decode(GistGet.self, from: resp.data)
        guard let file = decoded.files[Self.vaultFilename], file.truncated != true,
              let content = file.content,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let data = content.data(using: .utf8) else {
            throw SyncError.incompleteVault
        }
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

    private func exportLocalSnapshot(from db: FlowDatabase) -> SyncSnapshot {
        let expiresISO = db.getSetting("iphone_profile_expires_at")
        let expiresDate = expiresISO.flatMap { ISO8601DateFormatter().date(from: $0) }
        return SyncSnapshot(
            exportedAt: Date(),
            iphoneProfileExpiresAt: expiresDate,
            vocabulary: db.listVocabulary(includeDeleted: true),
            snippets: db.listSnippets(includeDeleted: true),
            tones: db.listTones(includeDeleted: true),
            appToneMappings: db.listAppToneMappings(includeDeleted: true),
            transforms: db.listTransforms(includeDeleted: true),
            notes: db.listNotes(includeDeleted: true),
            recentHistory: db.listHistory(limit: 200, includeDeleted: true)
        ).withoutLocalAudio()
    }

    private func importSnapshot(_ snapshot: SyncSnapshot, database db: FlowDatabase) throws {
        for v in snapshot.vocabulary { try db.upsertVocabulary(v, onlyIfNewer: true) }
        for s in snapshot.snippets { try db.upsertSnippet(s, onlyIfNewer: true) }
        for t in snapshot.tones { try db.upsertTone(t, onlyIfNewer: true) }
        for m in snapshot.appToneMappings { try db.upsertAppToneMapping(m, onlyIfNewer: true) }
        for tr in snapshot.transforms { try db.upsertTransform(tr, onlyIfNewer: true) }
        for n in snapshot.notes { try db.upsertNote(n, onlyIfNewer: true) }
        for h in snapshot.recentHistory { try db.upsertHistory(h, onlyIfNewer: true) }
        let formatter = ISO8601DateFormatter()
        if let exp = snapshot.iphoneProfileExpiresAt,
           exp > (db.getSetting("iphone_profile_expires_at").flatMap { formatter.date(from: $0) } ?? .distantPast) {
            try db.setSettings(["iphone_profile_expires_at": formatter.string(from: exp)])
        }
    }
}
