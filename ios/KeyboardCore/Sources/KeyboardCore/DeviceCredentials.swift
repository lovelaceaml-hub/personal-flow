import Foundation
import PersonalFlowContracts
import Security

/// The device token and pairing metadata. The credential namespace is always taken from
/// the injected build identity; an unconfigured process gets no production fallback.
public protocol SecretStore: Sendable {
    func secret(for key: String) -> String?
    func setSecret(_ value: String?, for key: String) throws
}

public struct KeychainSecretStore: SecretStore {
    public let service: String
    public let accessGroup: String

    /// Both values come from the signed bundle identity. Missing identity values use
    /// sentinels, so an unconfigured process cannot search a real credential namespace.
    public init(identity: PFIdentity? = PFIdentity.current) {
        self.service = identity?.keychainService ?? PFIdentity.unconfiguredKeychainService
        self.accessGroup = identity?.keychainAccessGroup ?? PFIdentity.unconfiguredKeychainAccessGroup
    }

    private func query(_ key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecAttrAccessGroup as String: accessGroup
        ]
    }

    /// Query construction is exercised without touching a real Keychain.
    func queryAttributes(for key: String) -> [String: Any] { query(key) }

    public func secret(for key: String) -> String? {
        var query = query(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func setSecret(_ value: String?, for key: String) throws {
        let query = query(key)
        guard let value else {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainError(status: status)
            }
            return
        }

        let data = Data(value.utf8)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let update = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else { throw KeychainError(status: update) }

        var insert = query
        insert.merge(attributes) { _, new in new }
        let add = SecItemAdd(insert as CFDictionary, nil)
        guard add == errSecSuccess else { throw KeychainError(status: add) }
    }

    public struct KeychainError: Error, Equatable {
        public let status: OSStatus
        public var localizedDescription: String {
            SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)"
        }
    }
}

/// Test double. Never shipped in a build that runs on the phone.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String]

    public init(_ initial: [String: String] = [:]) { values = initial }

    public func secret(for key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[key]
    }

    public func setSecret(_ value: String?, for key: String) throws {
        lock.lock(); defer { lock.unlock() }
        values[key] = value
    }
}

public struct PairedDevice: Codable, Sendable, Equatable {
    public let deviceID: Int
    public let deviceName: String
    public let pairedAt: Date

    public init(deviceID: Int, deviceName: String, pairedAt: Date) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.pairedAt = pairedAt
    }

    enum CodingKeys: String, CodingKey {
        case deviceID = "device_id"
        case deviceName = "device_name"
        case pairedAt = "paired_at"
    }
}

/// The app's authority to talk to the daemon: endpoint, token, and paired-device metadata.
public final class DeviceCredentials: @unchecked Sendable {
    private enum Key {
        static let token = "device_token"
        static let device = "paired_device"
        static let endpoint = "daemon_endpoint"
    }

    private let store: SecretStore
    private let defaults: UserDefaults
    private let lock = NSLock()

    /// Both targets use the injected App Group suite for the shared endpoint.
    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }

    public init(
        store: SecretStore? = nil,
        defaults: UserDefaults = DeviceCredentials.sharedDefaults,
        identity: PFIdentity? = PFIdentity.current
    ) {
        self.store = store ?? KeychainSecretStore(identity: identity)
        self.defaults = defaults
    }

    public var token: String? {
        lock.lock(); defer { lock.unlock() }
        return store.secret(for: Key.token)
    }

    public var isPaired: Bool { token != nil }

    public var pairedDevice: PairedDevice? {
        lock.lock(); defer { lock.unlock() }
        guard let text = store.secret(for: Key.device), let data = text.data(using: .utf8) else {
            return nil
        }
        return try? ContractCoding.decoder.decode(PairedDevice.self, from: data)
    }

    public var endpoint: DaemonEndpoint {
        get {
            lock.lock(); defer { lock.unlock() }
            guard let text = defaults.string(forKey: Key.endpoint),
                  let endpoint = DaemonEndpoint(text: text)
            else { return .default }
            return endpoint
        }
        set {
            lock.lock(); defer { lock.unlock() }
            defaults.set(newValue.displayText, forKey: Key.endpoint)
        }
    }

    public func save(claim: PairingClaimResponse, at now: Date = Date()) throws {
        let device = PairedDevice(
            deviceID: claim.deviceID, deviceName: claim.deviceName, pairedAt: now
        )
        let encoded = String(decoding: try ContractCoding.encoder.encode(device), as: UTF8.self)
        lock.lock(); defer { lock.unlock() }
        try store.setSecret(claim.token, for: Key.token)
        try store.setSecret(encoded, for: Key.device)
    }

    public func forget() throws {
        lock.lock(); defer { lock.unlock() }
        try store.setSecret(nil, for: Key.token)
        try store.setSecret(nil, for: Key.device)
    }

    /// Package-test-only query visibility. No real Keychain operation is performed.
    func keychainQueryAttributes(for key: String) -> [String: Any]? {
        (store as? KeychainSecretStore)?.queryAttributes(for: key)
    }
}
