import Foundation
import PersonalFlowContracts
import Security
import Testing
@testable import KeyboardCore

@Suite("Daemon endpoint parsing")
struct DaemonEndpointTests {

    @Test("the default is the tailscale serve address Phase 2 set up")
    func defaultEndpoint() {
        #expect(DaemonEndpoint.default.displayText
                == "https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444")
        #expect(DaemonEndpoint.default.dictateURL.absoluteString
                == "https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444/api/dictate")
    }

    @Test("it accepts what a person would actually type")
    func acceptsHumanInput() throws {
        #expect(DaemonEndpoint(text: "anthonys-macbook-pro.tailb0b3c2.ts.net:8444")?.displayText
                == "https://anthonys-macbook-pro.tailb0b3c2.ts.net:8444")
        #expect(DaemonEndpoint(text: "  https://mac.ts.net:8444/  ")?.displayText
                == "https://mac.ts.net:8444")
        // A pasted deep link should still pair; the path is not part of the endpoint.
        #expect(DaemonEndpoint(text: "https://mac.ts.net:8444/phone")?.displayText
                == "https://mac.ts.net:8444")
    }

    @Test("plain http is refused — the device token must never travel in the clear")
    func refusesInsecureAndEmpty() {
        #expect(DaemonEndpoint(text: "http://mac.ts.net:8444") == nil)
        #expect(DaemonEndpoint(text: "") == nil)
        #expect(DaemonEndpoint(text: "   ") == nil)
        #expect(DaemonEndpoint(text: "ftp://mac.ts.net") == nil)
    }

    @Test("route helpers build the paths the daemon actually serves")
    func routes() throws {
        let endpoint = try #require(DaemonEndpoint(text: "https://mac.ts.net:8444"))
        #expect(endpoint.pairingClaimURL.path == "/api/pairing/claim")
        #expect(endpoint.dictateURL.path == "/api/dictate")
        #expect(endpoint.lastDictationURL.path == "/api/history/last")
        #expect(endpoint.repolishURL.path == "/api/repolish")
    }
}

@Suite("Device credentials")
struct DeviceCredentialsTests {

    private func makeCredentials() -> (DeviceCredentials, InMemorySecretStore, UserDefaults) {
        let store = InMemorySecretStore()
        let defaults = UserDefaults(suiteName: "\(AppGroup.identifier).credentials-\(UUID().uuidString)")!
        return (
            DeviceCredentials(store: store, defaults: defaults, identity: PFIdentity.synthetic(suffix: "credentials")),
            store,
            defaults
        )
    }

    @Test("an unpaired phone has no token and reports so")
    func startsUnpaired() {
        let (credentials, _, _) = makeCredentials()
        #expect(credentials.token == nil)
        #expect(!credentials.isPaired)
        #expect(credentials.pairedDevice == nil)
        #expect(credentials.endpoint == .default)
    }

    @Test("claiming a code stores the token and who the Mac thinks we are")
    func savesClaim() throws {
        let (credentials, _, _) = makeCredentials()
        let claim = PairingClaimResponse(token: "t0ken-43-chars", deviceID: 7, deviceName: "iPhone")
        try credentials.save(claim: claim, at: Date(timeIntervalSince1970: 1_770_000_000))

        #expect(credentials.token == "t0ken-43-chars")
        #expect(credentials.isPaired)
        #expect(credentials.pairedDevice?.deviceID == 7)
        #expect(credentials.pairedDevice?.deviceName == "iPhone")
    }

    @Test("unpairing removes the token AND the device record")
    func forgetsEverything() throws {
        let (credentials, store, _) = makeCredentials()
        try credentials.save(claim: PairingClaimResponse(token: "t", deviceID: 1, deviceName: "iPhone"))
        try credentials.forget()

        #expect(credentials.token == nil)
        #expect(credentials.pairedDevice == nil)
        // Nothing left behind under any key — a leftover token is a live credential.
        #expect(store.secret(for: "device_token") == nil)
        #expect(store.secret(for: "paired_device") == nil)
    }

    @Test("the endpoint survives being changed and is validated on the way in")
    func endpointRoundTrips() throws {
        let (credentials, _, defaults) = makeCredentials()
        credentials.endpoint = try #require(DaemonEndpoint(text: "https://other.ts.net:8444"))
        #expect(credentials.endpoint.displayText == "https://other.ts.net:8444")

        // A garbage value written directly (an old build, a corrupted defaults plist) must
        // fall back to the default rather than producing a broken URL that fails oddly.
        defaults.set("not a url at all", forKey: "daemon_endpoint")
        #expect(credentials.endpoint == .default)
    }

    @Test("the token is never written into the App Group container")
    func tokenStaysOutOfTheSharedContainer() throws {
        // The keyboard extension can read the App Group. It has no network path and no use
        // for a credential, so the credential must not be somewhere it can see.
        let (credentials, store, defaults) = makeCredentials()
        try credentials.save(claim: PairingClaimResponse(token: "secret", deviceID: 1, deviceName: "iPhone"))
        let defaultsDump = defaults.dictionaryRepresentation().description
        #expect(!defaultsDump.contains("secret"))
        #expect(store.secret(for: "device_token") == "secret")
    }

    @Test("a synthetic identity is the only Keychain query namespace")
    func keychainQueryUsesSyntheticIdentity() {
        let identity = PFIdentity.synthetic(suffix: "keychain")
        let credentials = DeviceCredentials(
            defaults: UserDefaults(suiteName: "\(AppGroup.identifier).keychain")!,
            identity: identity
        )
        let query = credentials.keychainQueryAttributes(for: "device_token")
        #expect(query?[kSecAttrService as String] as? String == identity.keychainService)
        #expect(query?[kSecAttrAccessGroup as String] as? String == identity.keychainAccessGroup)
    }

    @Test("a missing identity uses only the unconfigured Keychain sentinels")
    func keychainQueryUsesUnconfiguredIdentity() {
        let store = KeychainSecretStore(identity: nil)
        #expect(store.service == PFIdentity.unconfiguredKeychainService)
        #expect(store.accessGroup == PFIdentity.unconfiguredKeychainAccessGroup)
        let credentials = DeviceCredentials(
            defaults: UserDefaults(suiteName: "\(AppGroup.identifier).keychain-unconfigured")!,
            identity: nil
        )
        let query = credentials.keychainQueryAttributes(for: "device_token")
        #expect(query?[kSecAttrService as String] as? String == PFIdentity.unconfiguredKeychainService)
        #expect(query?[kSecAttrAccessGroup as String] as? String == PFIdentity.unconfiguredKeychainAccessGroup)
    }
}
