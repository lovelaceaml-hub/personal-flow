import Foundation
import Security

/// Cloud API keys and encrypted Gist sync configuration stored strictly in Keychain.
public struct CloudConfig: Codable, Sendable, Equatable {
    public var openAIKey: String
    public var anthropicKey: String
    public var githubToken: String
    public var gistID: String
    public var gistAESKeyBase64: String
    public var openAIASRModel: String
    public var anthropicPolishModel: String
    public var anthropicCommandModel: String
    public var openAIFallbackPolishModel: String
    public var openAIFallbackCommandModel: String

    public init(
        openAIKey: String = "",
        anthropicKey: String = "",
        githubToken: String = "",
        gistID: String = "",
        gistAESKeyBase64: String = "",
        openAIASRModel: String = "gpt-4o-transcribe",
        anthropicPolishModel: String = "claude-haiku-4-5",
        anthropicCommandModel: String = "claude-sonnet-4-6",
        openAIFallbackPolishModel: String = "gpt-4.1-mini",
        openAIFallbackCommandModel: String = "gpt-4.1"
    ) {
        self.openAIKey = openAIKey
        self.anthropicKey = anthropicKey
        self.githubToken = githubToken
        self.gistID = gistID
        self.gistAESKeyBase64 = gistAESKeyBase64
        self.openAIASRModel = openAIASRModel
        self.anthropicPolishModel = anthropicPolishModel
        self.anthropicCommandModel = anthropicCommandModel
        self.openAIFallbackPolishModel = openAIFallbackPolishModel
        self.openAIFallbackCommandModel = openAIFallbackCommandModel
    }

    public var hasASRKey: Bool {
        !openAIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasAnthropicKey: Bool {
        !anthropicKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var hasPolishKey: Bool {
        hasAnthropicKey || hasASRKey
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
    public let ght: String
    public let gid: String
    public let aes: String

    public init(from config: CloudConfig) {
        self.v = 1
        self.oai = config.openAIKey
        self.ant = config.anthropicKey
        self.ght = config.githubToken
        self.gid = config.gistID
        self.aes = config.gistAESKeyBase64
    }

    public init(v: Int = 1, oai: String, ant: String, ght: String, gid: String, aes: String) {
        self.v = v
        self.oai = oai
        self.ant = ant
        self.ght = ght
        self.gid = gid
        self.aes = aes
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
        if !ght.isEmpty { next.githubToken = ght }
        if !gid.isEmpty { next.gistID = gid }
        if !aes.isEmpty { next.gistAESKeyBase64 = aes }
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
        var deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if let accessGroup {
            deleteQuery[kSecAttrAccessGroup as String] = accessGroup
        }
        SecItemDelete(deleteQuery as CFDictionary)

        var addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        if let accessGroup {
            addQuery[kSecAttrAccessGroup as String] = accessGroup
        }
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainVaultError.osStatus(status) }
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
    public static let defaultService = "com.anthony.personalflow.cloud"
    public static let defaultAccount = "cloud-config-v1"
    public static let iOSSharedGroupSuffix = "com.anthony.personalflow.shared"

    private let backend: KeychainBackend
    private let service: String
    private let account: String
    private let accessGroup: String?
    private let lock = NSLock()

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

    public func loadConfig() -> CloudConfig {
        lock.withLock {
            guard let data = try? backend.readData(service: service, account: account, accessGroup: accessGroup),
                  let decoded = try? JSONDecoder().decode(CloudConfig.self, from: data) else {
                return CloudConfig()
            }
            return decoded
        }
    }

    public func saveConfig(_ config: CloudConfig) throws {
        let data = try JSONEncoder().encode(config)
        try lock.withLock {
            try backend.writeData(data, service: service, account: account, accessGroup: accessGroup)
        }
    }

    public func clear() throws {
        try lock.withLock {
            try backend.deleteData(service: service, account: account, accessGroup: accessGroup)
        }
    }
}
