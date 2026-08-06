import Foundation
import PersonalFlowContracts
import Security

/// The device token, and where it is kept.
///
/// The plan says the phone's token lives in the **iOS Keychain** — the Phase 2 web page
/// could not (a web page has no Keychain), and `docs/DEFERRED.md` records that gap as
/// "the Phase 3 native app will use it". This is that.
///
/// **Phase 3B changed who may read it.** Phase 3 kept the token in an app-private keychain
/// item and said so proudly: "the keyboard has no network path at all, so it has no
/// business holding a credential". That reasoning died with the session ceremony. A
/// keyboard that cannot upload cannot dictate without opening the app first, which was
/// Anthony's entire complaint. So the item moved into a **shared keychain access group**
/// that both the app and the keyboard extension carry (`Config/*.entitlements`).
///
/// What did NOT change: the token is still a Keychain item, still sent as a header, still
/// never in a URL, still never logged, and still never written to the App Group container
/// as a plain file. A shared access group is enforced by the signature on both binaries;
/// a file in a shared container is enforced by nothing.

// MARK: - Store

/// Split out so the pairing and unpairing logic can be tested with `swift test` on the Mac
/// without writing to a real login keychain.
public protocol SecretStore: Sendable {
    func secret(for key: String) -> String?
    func setSecret(_ value: String?, for key: String) throws
}

public struct KeychainSecretStore: SecretStore {

    /// The shared access group both targets declare. The prefix is the team id, which is
    /// what `$(AppIdentifierPrefix)` expands to in the entitlements file — it has to be
    /// spelled out here because the Security framework wants the resolved string, and it
    /// is not a secret (it is already in `ios/Config/Shared.xcconfig`).
    public static let sharedAccessGroup = "U68DJQ225F.com.anthony.personalflow.shared"

    /// Where Phase 3 put the token: the app's implicit, app-private group. Named here only
    /// so the one-time migration can read from it and delete from it precisely.
    public static let appPrivateAccessGroup = "U68DJQ225F.com.anthony.personalflow"

    private let service: String
    private let accessGroup: String?

    /// - Parameter accessGroup: `nil` searches every group the running binary is entitled
    ///   to, which is what the migration read needs; the shared group is what both targets
    ///   use day to day. On macOS it is always nil — `swift test` runs unsigned, and an
    ///   access group there fails every call with `errSecMissingEntitlement`.
    public init(
        service: String = "com.anthony.personalflow.device",
        accessGroup: String? = KeychainSecretStore.defaultAccessGroup
    ) {
        self.service = service
        self.accessGroup = accessGroup
    }

    public static var defaultAccessGroup: String? {
        #if os(iOS)
        return sharedAccessGroup
        #else
        return nil
        #endif
    }

    private func query(_ key: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        if let accessGroup {
            query[kSecAttrAccessGroup as String] = accessGroup
        }
        return query
    }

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
        // AfterFirstUnlock, not WhenUnlocked: a dictation started from the keyboard can
        // finish uploading while the phone is in his pocket with the screen locked. With
        // WhenUnlocked the upload would fail with an unreadable token and look like a
        // network fault.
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
    private var values: [String: String] = [:]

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

// MARK: - Credentials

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

/// The app's authority to talk to the daemon: an endpoint (not secret) and a token (very
/// much secret), plus who the Mac thinks this device is.
public final class DeviceCredentials: @unchecked Sendable {

    private enum Key {
        static let token = "device_token"
        static let device = "paired_device"
        static let endpoint = "daemon_endpoint"
    }

    private let store: SecretStore
    private let defaults: UserDefaults
    private let lock = NSLock()

    /// Both targets read the endpoint, so it cannot live in `UserDefaults.standard` — an
    /// app extension has its own. The App Group suite is the one place both see.
    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: AppGroup.identifier) ?? .standard
    }

    public init(store: SecretStore = KeychainSecretStore(), defaults: UserDefaults = DeviceCredentials.sharedDefaults) {
        self.store = store
        self.defaults = defaults
    }

    /// The token itself. Deliberately not `@Published`, not logged, and never written to
    /// the App Group container as a file — it lives in the Keychain, in an access group
    /// both signed binaries declare.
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
        // Token first: a crash between the two leaves a usable token with an unknown
        // device name, which still works. The other order would leave a device record
        // claiming to be paired with no token behind it.
        try store.setSecret(claim.token, for: Key.token)
        try store.setSecret(encoded, for: Key.device)
    }

    public func forget() throws {
        lock.lock(); defer { lock.unlock() }
        try store.setSecret(nil, for: Key.token)
        try store.setSecret(nil, for: Key.device)
        // Belt and braces: if the migration ever failed part-way, a copy of the token is
        // still sitting in the old app-private group. "Unpair this iPhone" has to mean the
        // token is gone from this phone, not gone from the place we happen to read.
        if let legacyGroup = KeychainSecretStore.defaultAccessGroup == nil
            ? nil : KeychainSecretStore.appPrivateAccessGroup {
            let legacy = KeychainSecretStore(accessGroup: legacyGroup)
            try? legacy.setSecret(nil, for: Key.token)
            try? legacy.setSecret(nil, for: Key.device)
        }
    }

    // MARK: - Migration from the Phase 3 app-private storage

    /// Moves an existing pairing into the shared access group and the shared defaults.
    ///
    /// Anthony paired this iPhone under Phase 3, when the token was an app-private
    /// Keychain item and the endpoint lived in `UserDefaults.standard`. Neither is visible
    /// to the keyboard extension. Without this, the first launch after the 3B update would
    /// look exactly like a factory-fresh install — "not paired" — and he would have to go
    /// back to the Mac for a code he has no reason to expect to need again.
    ///
    /// Run by the **app** only, at launch. The keyboard cannot do it: the app-private item
    /// is unreadable from the extension by design, which is the whole reason this exists.
    ///
    /// Idempotent, and safe to interrupt. It reads the legacy value, writes the shared one,
    /// reads it back, and only then removes the legacy copy — so a crash anywhere in the
    /// middle leaves at least one usable copy rather than none.
    @discardableResult
    public static func migrateFromAppPrivateStorage(
        legacyStore: SecretStore = KeychainSecretStore(
            accessGroup: KeychainSecretStore.defaultAccessGroup == nil
                ? nil : KeychainSecretStore.appPrivateAccessGroup
        ),
        sharedStore: SecretStore = KeychainSecretStore(),
        legacyDefaults: UserDefaults = .standard,
        sharedDefaults: UserDefaults = DeviceCredentials.sharedDefaults
    ) -> Bool {
        // The endpoint is not a secret and is cheap to copy, so it is copied whenever the
        // shared side is empty — independently of the token, because a person can change
        // the address before pairing.
        if sharedDefaults.string(forKey: Key.endpoint) == nil,
           let legacyEndpoint = legacyDefaults.string(forKey: Key.endpoint) {
            sharedDefaults.set(legacyEndpoint, forKey: Key.endpoint)
        }

        // Once is once. Without this flag, "Unpair this iPhone" followed by a relaunch could
        // resurrect the pairing: `forget()` deletes the legacy copy with `try?`, and if that
        // one delete failed, the next launch would find a token in the old group and dutifully
        // move it back in. A one-way flag makes that impossible. (Phase 3B review.)
        let migratedKey = "credentials_migrated_to_shared_group"
        guard !sharedDefaults.bool(forKey: migratedKey) else { return false }
        guard sharedStore.secret(for: Key.token) == nil else {
            sharedDefaults.set(true, forKey: migratedKey)
            return false
        }
        // `legacyStore` has no access group, so this search covers every group the app is
        // entitled to — including the app-private one the Phase 3 item was written into.
        // The legacy store names the app-private group EXPLICITLY, and that is load-bearing
        // in both directions. A search with no group would also match the item just written
        // to the shared group; worse, `SecItemDelete` with no group deletes every match in
        // every accessible group — the cleanup below would have destroyed the migrated
        // token seconds after writing it.
        guard let token = legacyStore.secret(for: Key.token) else { return false }

        do {
            try sharedStore.setSecret(token, for: Key.token)
            if let device = legacyStore.secret(for: Key.device) {
                try sharedStore.setSecret(device, for: Key.device)
            }
        } catch {
            // The shared group is unavailable — an entitlement that did not make it into
            // the profile. Leave the legacy copy exactly where it is: the app still works,
            // and the keyboard reports honestly that it cannot reach the credential.
            return false
        }

        guard sharedStore.secret(for: Key.token) == token else { return false }
        // Read back and only then delete. Two copies of a token are untidy; zero is a
        // person re-pairing a phone for no reason.
        try? legacyStore.setSecret(nil, for: Key.token)
        try? legacyStore.setSecret(nil, for: Key.device)
        sharedDefaults.set(true, forKey: migratedKey)
        return true
    }
}
