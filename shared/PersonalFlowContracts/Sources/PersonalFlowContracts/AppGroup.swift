import Foundation

/// Layout of the shared App Group container, per docs/CONTRACTS.md.
///
/// ```
/// App Group container/
/// ├── host-state.json                 app writes
/// ├── commands/<seq>-<uuid>.json      keyboard writes, append-only
/// ├── results/<request_id>.json       app writes
/// └── acks/<request_id>.json          keyboard writes
/// ```
///
/// Every file has exactly ONE writer. Darwin notifications are wake-up hints only —
/// the files are the truth, so a missed notification must never lose an action.
public enum AppGroup {
    public static let identifier = "group.com.anthony.personalflow"

    /// `nil` when the App Group is unavailable — which on a free Apple Developer team is
    /// a real, expected possibility (Phase 0B hard gate). Callers must surface
    /// `app_group_unavailable` honestly rather than pretending the channel works.
    public static func containerURL(identifier: String = AppGroup.identifier) -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    public enum Subdirectory: String, CaseIterable, Sendable {
        case commands, results, acks
    }

    /// Whether the App Group channel actually WORKS — the Phase 0B hard gate.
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
        /// The error code to surface when this probe fails (docs/CONTRACTS.md taxonomy).
        public var errorCode: String? { isUsable ? nil : "app_group_unavailable" }

        enum CodingKeys: String, CodingKey {
            case identifier, availability, containerPath = "container_path", detail
        }
    }

    public static func probe(identifier: String = AppGroup.identifier) -> Probe {
        guard let container = containerURL(identifier: identifier) else {
            return Probe(
                identifier: identifier, availability: .containerMissing, containerPath: nil,
                detail: "containerURL(forSecurityApplicationGroupIdentifier:) returned nil — the App Group entitlement is not present in the running binary's profile."
            )
        }
        do {
            try createDirectories(container: container)
            let marker = container.appendingPathComponent(".probe-\(UUID().uuidString)", isDirectory: false)
            let payload = Data("personal-flow app group probe".utf8)
            try AppGroupIO.writeAtomically(payload, to: marker)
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

    public static func hostStateURL(container: URL) -> URL {
        container.appendingPathComponent("host-state.json", isDirectory: false)
    }

    public static func directoryURL(container: URL, _ subdirectory: Subdirectory) -> URL {
        container.appendingPathComponent(subdirectory.rawValue, isDirectory: true)
    }

    /// Command filenames are `<zero-padded seq>-<uuid>.json` so a lexicographic
    /// directory sort is also the delivery order.
    public static func commandURL(container: URL, sequence: Int, envelopeID: UUID) -> URL {
        let name = String(format: "%09d-%@.json", sequence, envelopeID.uuidString.lowercased())
        return directoryURL(container: container, .commands).appendingPathComponent(name, isDirectory: false)
    }

    public static func resultURL(container: URL, requestID: UUID) -> URL {
        directoryURL(container: container, .results)
            .appendingPathComponent("\(requestID.uuidString.lowercased()).json", isDirectory: false)
    }

    public static func ackURL(container: URL, requestID: UUID) -> URL {
        directoryURL(container: container, .acks)
            .appendingPathComponent("\(requestID.uuidString.lowercased()).json", isDirectory: false)
    }

    /// Where the KEYBOARD spools a recording it could not deliver.
    ///
    /// Phase 3B: the keyboard uploads its own dictations, so it needs somewhere durable to
    /// put a recording the Mac would not take. It cannot be the app's private spool — an
    /// extension cannot see that — and it must be somewhere the app CAN see, because
    /// retries are still the app's job. So it is a directory in the shared container, with
    /// the keyboard as the only writer of new entries and the app as the only drainer.
    public static func keyboardSpoolURL(container: URL) -> URL {
        container.appendingPathComponent("keyboard-spool", isDirectory: true)
    }

    /// What the keyboard knows about itself and the app cannot ask: whether Full Access is
    /// on. The app shows a "Finish setup" card from this; a stale or missing file is read
    /// as "not set up yet", which is the safe direction.
    public static func keyboardStateURL(container: URL) -> URL {
        container.appendingPathComponent("keyboard-state.json", isDirectory: false)
    }

    public static func createDirectories(container: URL) throws {
        for subdirectory in Subdirectory.allCases {
            try FileManager.default.createDirectory(
                at: directoryURL(container: container, subdirectory),
                withIntermediateDirectories: true
            )
        }
    }
}

// MARK: - Atomic single-writer IO

public enum AppGroupIO {
    /// Write to a temp file in the SAME directory, then rename. A reader therefore never
    /// observes a half-written file, and a crash mid-write leaves the previous version intact.
    public static func writeAtomically(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let temporary = directory.appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: false)
        try data.write(to: temporary, options: [.atomic])
        // Replacing an existing item needs replaceItemAt; a plain move fails if the
        // destination exists (host-state.json is rewritten constantly).
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: url)
        }
    }

    public static func write<Payload: Codable & Sendable>(_ envelope: Envelope<Payload>, to url: URL) throws {
        try writeAtomically(try ContractCoding.encoder.encode(envelope), to: url)
    }

    public static func read<Payload: Codable & Sendable>(
        _ type: Payload.Type,
        from url: URL
    ) throws -> Envelope<Payload> {
        try ContractCoding.decoder.decode(Envelope<Payload>.self, from: try Data(contentsOf: url))
    }

    /// Pending command files in delivery order. Skips `.tmp-` files still being written.
    public static func pendingCommandURLs(container: URL) throws -> [URL] {
        let directory = AppGroup.directoryURL(container: container, .commands)
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default
            .contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" && !$0.lastPathComponent.hasPrefix(".tmp-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}

// MARK: - Darwin notifications (wake-up hints ONLY)

public enum DarwinNotification: String, CaseIterable, Sendable {
    /// keyboard → app
    case recordStart = "com.anthony.personalflow.rec.start"
    case recordStop = "com.anthony.personalflow.rec.stop"
    case recordCancel = "com.anthony.personalflow.rec.cancel"
    /// app → keyboard, posted after every write
    case envelopeUpdated = "com.anthony.personalflow.env.updated"

    public func post() {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(rawValue as CFString),
            nil,
            nil,
            true
        )
    }

    /// The observer is process-wide and intentionally never removed for the life of the
    /// spike; `handler` may be called on an arbitrary thread.
    public func observe(_ handler: @escaping @Sendable () -> Void) {
        DarwinObserverRegistry.shared.register(name: self, handler: handler)
    }
}

private final class DarwinObserverRegistry: @unchecked Sendable {
    static let shared = DarwinObserverRegistry()
    private let lock = NSLock()
    private var handlers: [String: [@Sendable () -> Void]] = [:]

    func register(name: DarwinNotification, handler: @escaping @Sendable () -> Void) {
        lock.lock()
        let alreadyObserving = handlers[name.rawValue] != nil
        handlers[name.rawValue, default: []].append(handler)
        lock.unlock()

        guard !alreadyObserving else { return }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, name, _, _ in
                guard let observer, let name else { return }
                let registry = Unmanaged<DarwinObserverRegistry>.fromOpaque(observer).takeUnretainedValue()
                registry.fire(name.rawValue as String)
            },
            name.rawValue as CFString,
            nil,
            .deliverImmediately
        )
    }

    private func fire(_ name: String) {
        lock.lock()
        let handlers = self.handlers[name] ?? []
        lock.unlock()
        handlers.forEach { $0() }
    }
}
