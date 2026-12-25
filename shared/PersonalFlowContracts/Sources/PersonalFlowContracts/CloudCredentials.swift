import Foundation
import Security

/// Cloud API keys and encrypted Gist sync configuration stored strictly in Keychain.
public struct CloudConfig: Codable, Sendable, Equatable {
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
    /// Leave out words of distant voices from live dictation. Each device has its own switch.
    public var nearVoiceOnly: Bool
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
        nearVoiceOnly: Bool = false,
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
        self.nearVoiceOnly = nearVoiceOnly
        self.groqTurboEnabled = groqTurboEnabled
    }

    /// Whether somebody can write text in a style. Groq only does light cleanup.
    public var hasWritingService: Bool {
        [anthropicKey, openAIKey].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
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
        self.nearVoiceOnly = try c.decodeIfPresent(Bool.self, forKey: .nearVoiceOnly) ?? false
        self.groqTurboEnabled = try c.decodeIfPresent(Bool.self, forKey: .groqTurboEnabled) ?? true
    }

    // The saved name is the one older versions chose for live transcription, which is gone.
    // A saved recording goes to its successor. Keep every name an installed version may have saved.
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
        (hasDeepgramKey && realtimeStreamingEnabled) || hasASRKey || (hasGroqKey && groqTurboEnabled)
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
    /// The stored keys could not be read, so saving now would replace them with blanks.
    case readFailed

    public var errorDescription: String? {
        switch self {
        case .encodingFailed: return "The setup code could not be made."
        case .invalidQRPayload: return "This is not a Personal Flow setup code."
        case .osStatus(let status): return "Your keys could not be saved (\(status)). Reopen Personal Flow and try again."
        case .readFailed: return "Your saved keys can't be read right now, so nothing was changed. Reopen Personal Flow and try again."
        }
    }
}

public protocol KeychainBackend: Sendable {
    func readData(service: String, account: String, accessGroup: String?) throws -> Data?
    func writeData(_ data: Data, service: String, account: String, accessGroup: String?) throws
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
}

/// Thread-safe Keychain vault for Personal Flow cloud keys and sync secrets.
public final class KeychainVault: @unchecked Sendable {
    public static let defaultService = "com.anthony.personalflow.cloud"
    public static let defaultAccount = "cloud-config-v1"
    public static let iOSSharedGroupSuffix = "com.anthony.personalflow.shared"

    private let backend: KeychainBackend
    private let service: String
    private let account: String
    private let accessGroup: String?
    private let lock = NSLock()
    private var cachedConfig: CloudConfig?
    private var hasLoadedCache = false
    private var readFailed = false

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
        if let prefix = Bundle.main.infoDictionary?["AppIdentifierPrefix"] as? String, !prefix.isEmpty {
            return "\(prefix)\(iOSSharedGroupSuffix)"
        }
        if let seed = Bundle.main.infoDictionary?["TeamIdentifierPrefix"] as? String, !seed.isEmpty {
            return "\(seed)\(iOSSharedGroupSuffix)"
        }
        return "U68DJQ225F.\(iOSSharedGroupSuffix)"
        #else
        return nil
        #endif
    }

    /// True after the Keychain refused a read. The stored keys still exist; this app just cannot see them.
    public var isUnavailable: Bool { lock.withLock { readFailed } }

    public func loadConfigOrThrow() throws -> CloudConfig {
        try lock.withLock { try readLocked() }
    }

    /// Changes stored settings without ever replacing keys that could not be read.
    /// Every setter goes through here: it reads strictly, applies one change, and saves.
    @discardableResult
    public func updateConfig(_ change: (inout CloudConfig) -> Void) throws -> CloudConfig {
        try lock.withLock {
            var config = try readLocked()
            change(&config)
            try writeLocked(config)
            return config
        }
    }

    private func readLocked() throws -> CloudConfig {
        let data: Data?
        do {
            data = try backend.readData(service: service, account: account, accessGroup: accessGroup)
        } catch {
            readFailed = true
            throw error
        }
        readFailed = false
        guard let data else {
            cachedConfig = nil
            return CloudConfig()
        }
        let decoded = try JSONDecoder().decode(CloudConfig.self, from: data)
        cachedConfig = decoded
        hasLoadedCache = true
        return decoded
    }

    private func writeLocked(_ config: CloudConfig) throws {
        guard !readFailed else { throw KeychainVaultError.readFailed }
        let data = try JSONEncoder().encode(config)
        try backend.writeData(data, service: service, account: account, accessGroup: accessGroup)
        cachedConfig = config
        hasLoadedCache = true
    }

    public func loadConfig() -> CloudConfig {
        lock.withLock {
            if hasLoadedCache, let cachedConfig {
                return cachedConfig
            }
            do {
                return try readLocked()
            } catch {
                // Cache empty for this session so Keychain ACL denials never trigger an endless prompt loop.
                let empty = CloudConfig()
                cachedConfig = empty
                hasLoadedCache = true
                return empty
            }
        }
    }
}
