import Foundation
import Security

/// Cloud API keys and encrypted Gist sync configuration stored strictly in Keychain.
public struct CloudConfig: Codable, Sendable, Equatable {
    public var family: FamilyConnection? = nil
    public var offlineReady: Bool? = nil
    public var openAIKey: String
    public var anthropicKey: String
    public var groqKey: String
    public var deepgramKey: String
    public var githubToken: String
    public var gistID: String
    public var gistAESKeyBase64: String
    public var openAIASRModel: String
    public var anthropicPolishModel: String
    public var anthropicCommandModel: String
    public var openAIFallbackPolishModel: String
    public var openAIFallbackCommandModel: String
    public var realtimeStreamingEnabled: Bool
    public var groqTurboEnabled: Bool

    public init(
        openAIKey: String = "",
        anthropicKey: String = "",
        groqKey: String = "",
        deepgramKey: String = "",
        githubToken: String = "",
        gistID: String = "",
        gistAESKeyBase64: String = "",
        openAIASRModel: String = "gpt-4o-transcribe",
        anthropicPolishModel: String = "claude-haiku-5-5",
        anthropicCommandModel: String = "claude-sonnet-5-5",
        openAIFallbackPolishModel: String = "gpt-6-luna",
        openAIFallbackCommandModel: String = "gpt-6.1-terra",
        realtimeStreamingEnabled: Bool = true,
        groqTurboEnabled: Bool = true
    ) {
        self.openAIKey = openAIKey
        self.anthropicKey = anthropicKey
        self.groqKey = groqKey
        self.deepgramKey = deepgramKey
        self.githubToken = githubToken
        self.gistID = gistID
        self.gistAESKeyBase64 = gistAESKeyBase64
        self.openAIASRModel = openAIASRModel
        self.anthropicPolishModel = anthropicPolishModel
        self.anthropicCommandModel = anthropicCommandModel
        self.openAIFallbackPolishModel = openAIFallbackPolishModel
        self.openAIFallbackCommandModel = openAIFallbackCommandModel
        self.realtimeStreamingEnabled = realtimeStreamingEnabled
        self.groqTurboEnabled = groqTurboEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        offlineReady = try c.decodeIfPresent(Bool.self, forKey: .offlineReady)
        family = try c.decodeIfPresent(FamilyConnection.self, forKey: .family)
        self.openAIKey = try c.decodeIfPresent(String.self, forKey: .openAIKey) ?? ""
        self.anthropicKey = try c.decodeIfPresent(String.self, forKey: .anthropicKey) ?? ""
        self.groqKey = try c.decodeIfPresent(String.self, forKey: .groqKey) ?? ""
        self.deepgramKey = try c.decodeIfPresent(String.self, forKey: .deepgramKey) ?? ""
        self.githubToken = try c.decodeIfPresent(String.self, forKey: .githubToken) ?? ""
        self.gistID = try c.decodeIfPresent(String.self, forKey: .gistID) ?? ""
        self.gistAESKeyBase64 = try c.decodeIfPresent(String.self, forKey: .gistAESKeyBase64) ?? ""
        self.openAIASRModel = try c.decodeIfPresent(String.self, forKey: .openAIASRModel) ?? "gpt-4o-transcribe"
        let decodedPolish = try c.decodeIfPresent(String.self, forKey: .anthropicPolishModel) ?? "claude-haiku-5-5"
        self.anthropicPolishModel = (decodedPolish == "claude-haiku-4-5") ? "claude-haiku-5-5" : decodedPolish
        let decodedCommand = try c.decodeIfPresent(String.self, forKey: .anthropicCommandModel) ?? "claude-sonnet-5-5"
        self.anthropicCommandModel = (decodedCommand == "claude-sonnet-4-6") ? "claude-sonnet-5-5" : decodedCommand
        let decodedFallbackPolish = try c.decodeIfPresent(String.self, forKey: .openAIFallbackPolishModel) ?? "gpt-6-luna"
        self.openAIFallbackPolishModel = (decodedFallbackPolish == "gpt-4.1-mini" || decodedFallbackPolish == "gpt-4.1-nano") ? "gpt-6-luna" : decodedFallbackPolish
        let decodedFallbackCommand = try c.decodeIfPresent(String.self, forKey: .openAIFallbackCommandModel) ?? "gpt-6.1-terra"
        self.openAIFallbackCommandModel = (decodedFallbackCommand == "gpt-4.1") ? "gpt-6.1-terra" : decodedFallbackCommand
        self.realtimeStreamingEnabled = try c.decodeIfPresent(Bool.self, forKey: .realtimeStreamingEnabled) ?? true
        self.groqTurboEnabled = try c.decodeIfPresent(Bool.self, forKey: .groqTurboEnabled) ?? true
    }

    // The persisted model still selects Realtime. File transcription has a separate successor.
    var openAIFileASRModel: String {
        switch openAIASRModel {
        case "gpt-4o-transcribe", "gpt-4o-transcribe-2025-03-20", "gpt-live-transcribe":
            "gpt-transcribe"
        default:
            openAIASRModel
        }
    }

    public var hasASRKey: Bool {
        !openAIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasAnthropicKey: Bool {
        !anthropicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasGroqKey: Bool {
        !groqKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasDeepgramKey: Bool {
        !deepgramKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasAnyTranscriptionKey: Bool {
        offlineReady == true || (hasDeepgramKey && realtimeStreamingEnabled) || hasASRKey || (hasGroqKey && groqTurboEnabled)
    }

    public var hasPolishKey: Bool {
        hasAnthropicKey || (hasGroqKey && groqTurboEnabled) || hasASRKey
    }

    public var hasSyncConfig: Bool {
        !githubToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !gistID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !gistAESKeyBase64.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

/// Compact QR payload (`pf-provision-v1`) generated on Mac and scanned on iPhone.
public struct QRProvisioningPayload: Codable, Sendable, Equatable {
    public let v: Int
    public let oai: String
    public let ant: String
    public let grq: String
    public let dg: String?
    public let ght: String
    public let gid: String
    public let aes: String
    public let rts: Bool

    public init(from config: CloudConfig) {
        self.v = 1
        self.oai = config.openAIKey
        self.ant = config.anthropicKey
        self.grq = config.groqKey
        self.dg = config.deepgramKey.isEmpty ? nil : config.deepgramKey
        self.ght = config.githubToken
        self.gid = config.gistID
        self.aes = config.gistAESKeyBase64
        self.rts = config.realtimeStreamingEnabled
    }

    public init(v: Int = 1, oai: String, ant: String, grq: String = "", dg: String? = nil, ght: String, gid: String, aes: String, rts: Bool = true) {
        self.v = v
        self.oai = oai
        self.ant = ant
        self.grq = grq
        self.dg = dg
        self.ght = ght
        self.gid = gid
        self.aes = aes
        self.rts = rts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.v = try c.decode(Int.self, forKey: .v)
        self.oai = try c.decodeIfPresent(String.self, forKey: .oai) ?? ""
        self.ant = try c.decodeIfPresent(String.self, forKey: .ant) ?? ""
        self.grq = try c.decodeIfPresent(String.self, forKey: .grq) ?? ""
        self.dg = try c.decodeIfPresent(String.self, forKey: .dg)
        self.ght = try c.decodeIfPresent(String.self, forKey: .ght) ?? ""
        self.gid = try c.decodeIfPresent(String.self, forKey: .gid) ?? ""
        self.aes = try c.decodeIfPresent(String.self, forKey: .aes) ?? ""
        self.rts = try c.decodeIfPresent(Bool.self, forKey: .rts) ?? true
    }

    public func encodeToString() throws -> String {
        let data = try JSONEncoder().encode(self)
        guard let str = String(data: data, encoding: .utf8) else {
            throw KeychainVaultError.encodingFailed
        }
        return str
    }

    public static func decode(from string: String) throws -> QRProvisioningPayload {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else {
            throw KeychainVaultError.invalidQRPayload
        }
        let payload = try JSONDecoder().decode(QRProvisioningPayload.self, from: data)
        guard payload.v == 1 else {
            throw KeychainVaultError.invalidQRPayload
        }
        return payload
    }

    public func applying(to existing: CloudConfig) -> CloudConfig {
        var next = existing
        if !oai.isEmpty { next.openAIKey = oai }
        if !ant.isEmpty { next.anthropicKey = ant }
        if !grq.isEmpty { next.groqKey = grq }
        if let dg, !dg.isEmpty { next.deepgramKey = dg }
        if !ght.isEmpty { next.githubToken = ght }
        if !gid.isEmpty { next.gistID = gid }
        if !aes.isEmpty { next.gistAESKeyBase64 = aes }
        next.realtimeStreamingEnabled = rts
        return next
    }
}

public enum KeychainVaultError: Error, LocalizedError, Sendable {
    case encodingFailed
    case invalidQRPayload
    case osStatus(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed: return "Could not encode provisioning payload."
        case .invalidQRPayload: return "Invalid Personal Flow QR code."
        case .osStatus(let status): return "Keychain operation failed (status \(status))."
        }
    }
}

public protocol KeychainBackend: Sendable {
    func readData(service: String, account: String, accessGroup: String?) throws -> Data?
    func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws
    func deleteData(service: String, account: String, accessGroup: String?) throws
}

/// Isolated configuration for diagnostics. Never reads or modifies a user's Keychain item.
private struct ReadOnlyConfig: KeychainBackend {
    let config: CloudConfig

    func readData(service: String, account: String, accessGroup: String?) throws -> Data? {
        try JSONEncoder().encode(config)
    }

    func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws {
        throw CocoaError(.fileWriteNoPermission)
    }

    func deleteData(service: String, account: String, accessGroup: String?) throws {
        throw CocoaError(.fileWriteNoPermission)
    }
}

public struct SystemKeychainBackend: KeychainBackend {
    public init() {}

    public func readData(service: String, account: String, accessGroup: String?) throws -> Data? {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainVaultError.osStatus(status) }
        return result as? Data
    }

    public func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws {
        var matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let accessGroup {
            matchQuery[kSecAttrAccessGroup as String] = accessGroup
        }

        let updateAttrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        guard updateStatus == errSecItemNotFound else {
            throw KeychainVaultError.osStatus(updateStatus)
        }

        var addQuery = matchQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainVaultError.osStatus(addStatus) }
    }

    public func deleteData(service: String, account: String, accessGroup: String?) throws {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainVaultError.osStatus(status)
        }
    }
}

/// Thread-safe Keychain vault for Personal Flow cloud keys and sync secrets.
public final class KeychainVault: @unchecked Sendable {
    public static let defaultService = "app.personalflow.pff13dffad81c8.cloud"
    public static let defaultAccount = "cloud-config-v1"
    public static let iOSSharedGroupSuffix = "app.personalflow.pff13dffad81c8.shared"

    private let backend: KeychainBackend
    private let service: String
    private let account: String
    private let accessGroup: String?
    private let lock = NSLock()
    private var cachedConfig: CloudConfig?
    private var hasLoadedCache = false

    public init(
        backend: KeychainBackend = SystemKeychainBackend(),
        service: String = KeychainVault.defaultService,
        account: String = KeychainVault.defaultAccount,
        accessGroup: String? = KeychainVault.resolveDefaultAccessGroup()
    ) {
        self.backend = backend
        self.service = service
        self.account = account
        self.accessGroup = accessGroup
    }

    public convenience init(readOnly config: CloudConfig) {
        self.init(backend: ReadOnlyConfig(config: config), accessGroup: nil)
    }

    public static func resolveDefaultAccessGroup() -> String? {
        #if os(iOS)
        if let prefix = Bundle.main.infoDictionary?["AppIdentifierPrefix"] as? String, prefix.hasSuffix("."), !prefix.contains("$") {
            return "\(prefix)\(iOSSharedGroupSuffix)"
        }
        if let seed = Bundle.main.infoDictionary?["TeamIdentifierPrefix"] as? String, seed.hasSuffix("."), !seed.contains("$") {
            return "\(seed)\(iOSSharedGroupSuffix)"
        }
        return nil
        #else
        return nil
        #endif
    }

    public func loadConfigOrThrow() throws -> CloudConfig {
        try lock.withLock {
            guard let data = try backend.readData(service: service, account: account, accessGroup: accessGroup) else {
                cachedConfig = nil
                return CloudConfig()
            }
            let decoded = try JSONDecoder().decode(CloudConfig.self, from: data)
            cachedConfig = decoded
            hasLoadedCache = true
            return decoded
        }
    }

    public func loadConfig() -> CloudConfig {
        lock.withLock {
            if hasLoadedCache, let cachedConfig {
                return cachedConfig
            }
            do {
                guard let data = try backend.readData(service: service, account: account, accessGroup: accessGroup) else {
                    return CloudConfig()
                }
                let decoded = try JSONDecoder().decode(CloudConfig.self, from: data)
                cachedConfig = decoded
                hasLoadedCache = true
                return decoded
            } catch {
                // Cache empty for this session so Keychain ACL denials never trigger an endless prompt loop.
                let empty = CloudConfig()
                cachedConfig = empty
                hasLoadedCache = true
                return empty
            }
        }
    }

    public func saveConfig(_ config: CloudConfig) throws {
        let data = try JSONEncoder().encode(config)
        try lock.withLock {
            try backend.writeData(data, service: service, account: account, accessGroup: accessGroup)
            cachedConfig = config
            hasLoadedCache = true
        }
    }

    public func clear() throws {
        try lock.withLock {
            try backend.deleteData(service: service, account: account, accessGroup: accessGroup)
            cachedConfig = nil
            hasLoadedCache = true
        }
    }
}
