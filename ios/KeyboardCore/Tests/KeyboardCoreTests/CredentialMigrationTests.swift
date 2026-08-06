import Foundation
import PersonalFlowContracts
import Testing
@testable import KeyboardCore

/// Anthony paired this iPhone under Phase 3, when the token was an app-private Keychain
/// item the keyboard extension could not read. Phase 3B moves it to a shared access group.
/// If that move is wrong in either direction the symptom is the same and it is bad: the app
/// says "not paired" and he goes back to the Mac for a code he should never need again.
@Suite("Moving an existing pairing into the shared Keychain group")
struct CredentialMigrationTests {

    private func defaults(_ name: String) -> UserDefaults {
        let suite = UserDefaults(suiteName: "pf-migration-\(name)")!
        suite.removePersistentDomain(forName: "pf-migration-\(name)")
        return suite
    }

    @Test("an existing token moves across, and the old copy is removed")
    func migratesToken() {
        let legacy = InMemorySecretStore([
            "device_token": "token-from-phase-3",
            "paired_device": #"{"device_id":4,"device_name":"iPhone","paired_at":"2026-08-06T10:00:00Z"}"#
        ])
        let shared = InMemorySecretStore()
        let legacyDefaults = defaults("a-legacy")
        legacyDefaults.set("https://mac.example.ts.net:8444", forKey: "daemon_endpoint")
        let sharedDefaults = defaults("a-shared")

        let moved = DeviceCredentials.migrateFromAppPrivateStorage(
            legacyStore: legacy, sharedStore: shared,
            legacyDefaults: legacyDefaults, sharedDefaults: sharedDefaults
        )

        #expect(moved)
        #expect(shared.secret(for: "device_token") == "token-from-phase-3")
        #expect(shared.secret(for: "paired_device") != nil)
        // Two live copies of a credential is one too many, and unpairing must mean gone.
        #expect(legacy.secret(for: "device_token") == nil)
        // The endpoint is not secret, but it is just as necessary: the keyboard cannot
        // reach a Mac whose address it does not know.
        #expect(sharedDefaults.string(forKey: "daemon_endpoint") == "https://mac.example.ts.net:8444")
    }

    @Test("running it twice changes nothing the second time")
    func idempotent() {
        let legacy = InMemorySecretStore(["device_token": "t"])
        let shared = InMemorySecretStore()
        let arguments = (defaults("b-legacy"), defaults("b-shared"))

        #expect(DeviceCredentials.migrateFromAppPrivateStorage(
            legacyStore: legacy, sharedStore: shared,
            legacyDefaults: arguments.0, sharedDefaults: arguments.1) == true)
        #expect(DeviceCredentials.migrateFromAppPrivateStorage(
            legacyStore: legacy, sharedStore: shared,
            legacyDefaults: arguments.0, sharedDefaults: arguments.1) == false)
        #expect(shared.secret(for: "device_token") == "t")
    }

    @Test("a token already in the shared group is never overwritten by a stale one")
    func neverClobbersTheCurrentToken() {
        // Re-pairing writes straight to the shared group. If a stale app-private token
        // survived — a migration that failed half way — this must not undo the new pairing.
        let legacy = InMemorySecretStore(["device_token": "old-revoked-token"])
        let shared = InMemorySecretStore(["device_token": "current-token"])

        let moved = DeviceCredentials.migrateFromAppPrivateStorage(
            legacyStore: legacy, sharedStore: shared,
            legacyDefaults: defaults("c-legacy"), sharedDefaults: defaults("c-shared")
        )

        #expect(moved == false)
        #expect(shared.secret(for: "device_token") == "current-token")
    }

    @Test("nothing to move is not an error")
    func freshInstall() {
        let shared = InMemorySecretStore()
        #expect(DeviceCredentials.migrateFromAppPrivateStorage(
            legacyStore: InMemorySecretStore(), sharedStore: shared,
            legacyDefaults: defaults("d-legacy"), sharedDefaults: defaults("d-shared")) == false)
        #expect(shared.secret(for: "device_token") == nil)
    }

    @Test("an endpoint already set on the shared side wins")
    func sharedEndpointWins() {
        let legacyDefaults = defaults("e-legacy")
        legacyDefaults.set("https://old.ts.net:8444", forKey: "daemon_endpoint")
        let sharedDefaults = defaults("e-shared")
        sharedDefaults.set("https://new.ts.net:8444", forKey: "daemon_endpoint")

        _ = DeviceCredentials.migrateFromAppPrivateStorage(
            legacyStore: InMemorySecretStore(), sharedStore: InMemorySecretStore(),
            legacyDefaults: legacyDefaults, sharedDefaults: sharedDefaults
        )
        #expect(sharedDefaults.string(forKey: "daemon_endpoint") == "https://new.ts.net:8444")
    }

    @Test("the two access groups are different, and neither is a prefix search")
    func groupsAreDistinct() {
        // A single typo here — the same string in both constants — would make the
        // migration's "delete the legacy copy" step delete the token it just wrote.
        #expect(KeychainSecretStore.sharedAccessGroup != KeychainSecretStore.appPrivateAccessGroup)
        #expect(KeychainSecretStore.sharedAccessGroup.hasSuffix(".shared"))
    }
}
