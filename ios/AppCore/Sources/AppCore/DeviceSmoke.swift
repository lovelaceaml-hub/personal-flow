#if os(iOS)
import Foundation
import PersonalFlowContracts
import Security

/// The device-only smoke contract. It records only identity, namespace, and round-trip
/// facts; it never includes audio, transcript text, tokens, device identifiers, or user data.
/// A keyboard acknowledgement is accepted for any request nonce this app issued in its bounded
/// history of 20, because the keyboard can only ack a request written before it appeared.
public enum DeviceSmoke {
    private struct Marker: Codable {
        let firstSeen: String
        let generation: Int

        enum CodingKeys: String, CodingKey {
            case firstSeen = "first_seen"
            case generation
        }
    }

    private struct SmokeRequestHistory: Codable {
        let nonces: [String]
    }

    private struct Payload: Codable {
        let nonce: String
        let profile: String
        let appBundleID: String
        let displayName: String
        let identityConfigured: Bool
        let appGroup: String
        let appGroupProbe: String
        let markerGeneration: Int
        let markerFirstSeen: String
        let keychainService: String
        let keychainAccessGroup: String
        let keychainRoundtrip: String
        let keyboardAckSeen: Bool
        let sourceCommit: String
        let sourceDirty: String

        enum CodingKeys: String, CodingKey {
            case nonce
            case profile
            case appBundleID = "app_bundle_id"
            case displayName = "display_name"
            case identityConfigured = "identity_configured"
            case appGroup = "app_group"
            case appGroupProbe = "app_group_probe"
            case markerGeneration = "marker_generation"
            case markerFirstSeen = "marker_first_seen"
            case keychainService = "keychain_service"
            case keychainAccessGroup = "keychain_access_group"
            case keychainRoundtrip = "keychain_roundtrip"
            case keyboardAckSeen = "keyboard_ack_seen"
            case sourceCommit = "source_commit"
            case sourceDirty = "source_dirty"
        }
    }

    public static func runIfRequested() {
        guard let smokeArgument = ProcessInfo.processInfo.arguments.first(where: {
            $0 == "--pf-smoke" || $0.hasPrefix("--pf-smoke=")
        }) else { return }
        let nonce = smokeArgument == "--pf-smoke"
            ? ""
            : String(smokeArgument.dropFirst("--pf-smoke=".count))

        let identity = PFIdentity.current
        let probe = AppGroup.probe()
        let container = probe.isUsable ? AppGroup.containerURL() : nil
        let existingHistory = container.map(loadRequestHistory(in:)) ?? []
        let history = SmokeAckPolicy.appending(nonce, to: existingHistory)
        if let container,
           let historyData = try? JSONEncoder().encode(SmokeRequestHistory(nonces: history)) {
            try? AppGroupIO.writeAtomically(
                historyData,
                to: container.appendingPathComponent("smoke-request-history.json", isDirectory: false)
            )
        }
        if let container,
           let requestData = try? JSONSerialization.data(withJSONObject: [
               "nonce": nonce,
               "requested_at": ISO8601DateFormatter().string(from: Date())
           ], options: []) {
            try? AppGroupIO.writeAtomically(
                requestData,
                to: container.appendingPathComponent("smoke-request.json", isDirectory: false)
            )
        }
        let marker = probe.isUsable
            ? updateMarker(in: container)
            : (generation: 0, firstSeen: "")
        let ackURL = container?.appendingPathComponent("keyboard-smoke-ack.json", isDirectory: false)
        let ackNonce = ackURL.flatMap { url -> String? in
            guard let data = try? Data(contentsOf: url),
                  let raw = try? JSONSerialization.jsonObject(with: data),
                  let object = raw as? [String: Any],
                  let ackNonce = object["nonce"] as? String else { return nil }
            return ackNonce
        }
        let ackedAt = ackURL.flatMap { url -> Date? in
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
                return nil
            }
            return attributes[.modificationDate] as? Date
        }
        let keyboardAckSeen = SmokeAckPolicy.ackMatches(
            ackNonce: ackNonce,
            ackedAt: ackedAt,
            now: Date(),
            history: history
        )
        let payload = Payload(
            nonce: nonce,
            profile: identity?.profile ?? "unconfigured",
            appBundleID: Bundle.main.bundleIdentifier ?? "",
            displayName: identity?.displayName ?? "Unconfigured Personal Flow",
            identityConfigured: identity != nil,
            appGroup: AppGroup.identifier,
            appGroupProbe: probe.availability.rawValue,
            markerGeneration: marker.generation,
            markerFirstSeen: marker.firstSeen,
            keychainService: identity?.keychainService ?? PFIdentity.unconfiguredKeychainService,
            keychainAccessGroup: identity?.keychainAccessGroup ?? PFIdentity.unconfiguredKeychainAccessGroup,
            keychainRoundtrip: keychainRoundTrip(identity: identity),
            keyboardAckSeen: keyboardAckSeen,
            sourceCommit: identity?.sourceCommit ?? "",
            sourceDirty: identity?.sourceDirty ?? "unknown"
        )

        guard let data = try? JSONEncoder().encode(payload) else { return }
        writeToDocuments(data)
        let line = String(decoding: data, as: UTF8.self)
        FileHandle.standardOutput.write(Data("PF_SMOKE \(line)\n".utf8))
    }

    private static func loadRequestHistory(in container: URL) -> [String] {
        let url = container.appendingPathComponent("smoke-request-history.json", isDirectory: false)
        guard let data = try? Data(contentsOf: url),
              let history = try? JSONDecoder().decode(SmokeRequestHistory.self, from: data)
        else { return [] }
        return history.nonces
    }

    private static func updateMarker(in container: URL?) -> (generation: Int, firstSeen: String) {
        guard let container else { return (0, "") }
        let url = container.appendingPathComponent("smoke-marker.json", isDirectory: false)
        let existing = (try? Data(contentsOf: url)).flatMap {
            try? JSONDecoder().decode(Marker.self, from: $0)
        }
        let firstSeen = existing?.firstSeen ?? ISO8601DateFormatter().string(from: Date())
        let generation = (existing?.generation ?? 0) + 1
        let marker = Marker(firstSeen: firstSeen, generation: generation)
        if let data = try? JSONEncoder().encode(marker) {
            try? AppGroupIO.writeAtomically(data, to: url)
        }
        return (generation, firstSeen)
    }

    private static func writeToDocuments(_ data: Data) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }
        try? FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
        try? data.write(to: documents.appendingPathComponent("pf-smoke.json"), options: [.atomic])
    }

    private static func keychainRoundTrip(identity: PFIdentity?) -> String {
        let service = identity?.keychainService ?? PFIdentity.unconfiguredKeychainService
        let accessGroup = identity?.keychainAccessGroup ?? PFIdentity.unconfiguredKeychainAccessGroup
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccessGroup as String: accessGroup,
            kSecAttrAccount as String: "pf-smoke"
        ]
        let cleanup = SecItemDelete(query as CFDictionary)
        guard cleanup == errSecSuccess || cleanup == errSecItemNotFound else {
            return "failed:\(cleanup)"
        }

        var insert = query
        insert[kSecValueData as String] = Data("synthetic".utf8)
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let add = SecItemAdd(insert as CFDictionary, nil)
        guard add == errSecSuccess else { return "failed:\(add)" }

        var item: CFTypeRef?
        let copy = SecItemCopyMatching(query.merging(
            [kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne],
            uniquingKeysWith: { _, new in new }
        ) as CFDictionary, &item)
        let valueOK = (item as? Data) == Data("synthetic".utf8)
        let delete = SecItemDelete(query as CFDictionary)
        guard copy == errSecSuccess, valueOK else { return "failed:\(copy)" }
        guard delete == errSecSuccess || delete == errSecItemNotFound else {
            return "failed:\(delete)"
        }
        return "ok"
    }
}
#endif
