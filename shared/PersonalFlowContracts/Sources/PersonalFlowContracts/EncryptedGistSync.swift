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

    public func contentEquals(_ other: SyncSnapshot?) -> Bool {
        guard let other else { return false }
        return schemaVersion == other.schemaVersion
            && iphoneProfileExpiresAt == other.iphoneProfileExpiresAt
            && vocabulary.sorted(by: { $0.id < $1.id }) == other.vocabulary.sorted(by: { $0.id < $1.id })
            && snippets.sorted(by: { $0.id < $1.id }) == other.snippets.sorted(by: { $0.id < $1.id })
            && tones.sorted(by: { $0.id < $1.id }) == other.tones.sorted(by: { $0.id < $1.id })
            && appToneMappings.sorted(by: { $0.bundleID < $1.bundleID }) == other.appToneMappings.sorted(by: { $0.bundleID < $1.bundleID })
            && transforms.sorted(by: { $0.id < $1.id }) == other.transforms.sorted(by: { $0.id < $1.id })
            && notes.sorted(by: { $0.id < $1.id }) == other.notes.sorted(by: { $0.id < $1.id })
            && recentHistory.sorted(by: { $0.id < $1.id }) == other.recentHistory.sorted(by: { $0.id < $1.id })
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
    case decryptionFailed
    case githubError(Int, String)

    public var errorDescription: String? {
        switch self {
        case .missingConfig: return "GitHub Gist sync is not configured."
        case .invalidAESKey: return "Invalid AES-256 encryption key."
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
        let plain = try ContractCoding.encoder.encode(snapshot)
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
            return try ContractCoding.decoder.decode(SyncSnapshot.self, from: plain)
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
        let local = exportLocalSnapshot(from: database)
        let merged = Self.merge(local: local, remote: remote)

        try applyMergedToDatabase(merged, database: database)
        if !merged.contentEquals(remote) {
            try await pushRemote(merged, gistID: config.gistID, token: config.githubToken, keyBase64: config.gistAESKeyBase64)
        }
        try? database.setSettings(["last_sync_at": ISO8601DateFormatter().string(from: Date())])
        return merged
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

    private func fetchRemote(gistID: String, token: String, keyBase64: String) async throws -> SyncSnapshot? {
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
            struct FileItem: Decodable { let content: String? }
            let files: [String: FileItem]
        }
        let decoded = try JSONDecoder().decode(GistGet.self, from: resp.data)
        guard let content = decoded.files[Self.vaultFilename]?.content,
              !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let data = content.data(using: .utf8) else {
            return nil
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
        // Strip local audio file paths from synced history; audio remains strictly local.
        let historyTextOnly = db.listHistory(limit: 200, includeDeleted: true).map { item -> HistoryItem in
            var copy = item
            copy.audioRelPath = nil
            return copy
        }
        return SyncSnapshot(
            exportedAt: Date(),
            iphoneProfileExpiresAt: expiresDate,
            vocabulary: db.listVocabulary(includeDeleted: true),
            snippets: db.listSnippets(includeDeleted: true),
            tones: db.listTones(includeDeleted: true),
            appToneMappings: db.listAppToneMappings(includeDeleted: true),
            transforms: db.listTransforms(includeDeleted: true),
            notes: db.listNotes(includeDeleted: true),
            recentHistory: historyTextOnly
        )
    }

    private func applyMergedToDatabase(_ snapshot: SyncSnapshot, database db: FlowDatabase) throws {
        for v in snapshot.vocabulary { try db.upsertVocabulary(v) }
        for s in snapshot.snippets { try db.upsertSnippet(s) }
        for t in snapshot.tones { try db.upsertTone(t) }
        for m in snapshot.appToneMappings { try db.upsertAppToneMapping(m) }
        for tr in snapshot.transforms { try db.upsertTransform(tr) }
        for n in snapshot.notes { try db.upsertNote(n) }
        for h in snapshot.recentHistory { try db.upsertHistory(h) }
        if let exp = snapshot.iphoneProfileExpiresAt {
            try db.setSettings(["iphone_profile_expires_at": ISO8601DateFormatter().string(from: exp)])
        }
    }
}
