import Foundation

/// Shared storage for the iPhone app and keyboard extension.
public enum AppGroup {
    public static let identifier = "group.com.anthony.personalflow"

    /// `nil` when the App Group is unavailable — which on a free Apple Developer team is
    /// a real possibility. Callers must surface
    /// `app_group_unavailable` honestly rather than pretending the channel works.
    public static func containerURL(identifier: String = AppGroup.identifier) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    /// Whether the App Group channel actually works.
    ///
    /// `containerURL` alone is not proof. On iOS an unentitled group id returns nil, but on
    /// macOS the same call happily hands back a `~/Library/Group Containers/<id>` path for a
    /// group the process was never entitled to (verified 2026-08-05). So availability is
    /// decided by a real create + write + read-back round trip, never by nil-ness.
    public struct Probe: Codable, Sendable, Equatable {
        public enum Availability: String, Codable, Sendable {
            case ok
            case containerMissing = "container_missing"
            case notWritable = "not_writable"
        }

        public let identifier: String
        public let availability: Availability
        public let containerPath: String?
        public let detail: String?

        public var isUsable: Bool { availability == .ok }

        enum CodingKeys: String, CodingKey {
            case identifier, availability, containerPath = "container_path", detail
        }
    }

    /// `container` is for tests: the simulator app is not signed, so it has no shared folder of its own.
    public static func probe(identifier: String = AppGroup.identifier, container: URL? = nil) -> Probe {
        guard let container = container ?? containerURL(identifier: identifier) else {
            return Probe(
                identifier: identifier, availability: .containerMissing, containerPath: nil,
                detail: "containerURL(forSecurityApplicationGroupIdentifier:) returned nil — the App Group entitlement is not present in the running binary's profile."
            )
        }
        do {
            try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
            let marker = container.appendingPathComponent(".probe-\(UUID().uuidString)", isDirectory: false)
            let payload = Data("personal-flow app group probe".utf8)
            try payload.write(to: marker, options: .atomic)
            defer { try? FileManager.default.removeItem(at: marker) }
            guard try Data(contentsOf: marker) == payload else {
                return Probe(
                    identifier: identifier, availability: .notWritable, containerPath: container.path,
                    detail: "probe file read back with different contents"
                )
            }
            return Probe(identifier: identifier, availability: .ok, containerPath: container.path, detail: nil)
        } catch {
            return Probe(
                identifier: identifier, availability: .notWritable, containerPath: container.path,
                detail: String(describing: error)
            )
        }
    }
}
