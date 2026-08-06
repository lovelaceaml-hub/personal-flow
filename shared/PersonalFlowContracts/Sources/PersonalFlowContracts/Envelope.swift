import Foundation

/// The App Group envelope from docs/CONTRACTS.md ("App Group protocol").
/// Golden example: contracts/fixtures/appgroup_envelope.json — that file is the canon;
/// these types exist to match it, never the other way round.
///
/// Contracts v1 is FROZEN: additive changes only (new optional fields), and any change
/// edits docs/CONTRACTS.md plus the fixtures in the same commit.
public struct Envelope<Payload: Codable & Sendable>: Codable, Sendable {
    public let version: Int
    public let kind: EnvelopeKind
    public let envelopeID: UUID
    /// Optional in Swift only because `host-state.json` describes a session, not a request.
    /// Every command/result/ack envelope MUST carry one. See Phase 0B open items.
    public let requestID: UUID?
    public let revision: Int
    public let createdAt: Date
    public let expiresAt: Date
    public let owner: Owner
    public let payload: Payload

    public init(
        version: Int = 1,
        kind: EnvelopeKind,
        envelopeID: UUID = UUID(),
        requestID: UUID?,
        revision: Int = 1,
        createdAt: Date,
        expiresAt: Date,
        owner: Owner,
        payload: Payload
    ) {
        self.version = version
        self.kind = kind
        self.envelopeID = envelopeID
        self.requestID = requestID
        self.revision = revision
        self.createdAt = createdAt
        self.expiresAt = expiresAt
        self.owner = owner
        self.payload = payload
    }

    enum CodingKeys: String, CodingKey {
        case version
        case kind
        case envelopeID = "envelope_id"
        case requestID = "request_id"
        case revision
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case owner
        case payload
    }

    /// True when `now` is at or past `expires_at`. Auto-insert requires a non-expired
    /// envelope whose request id, keyboard instance id and generation all match.
    public func isExpired(now: Date = Date()) -> Bool { now >= expiresAt }
}

public enum EnvelopeKind: String, Codable, Sendable {
    case command
    case hostState = "host_state"
    case result
    case ack
    /// Phase 3B, additive: keyboard → app, written to `keyboard-state.json`.
    case keyboardState = "keyboard_state"
}

public struct Owner: Codable, Sendable, Equatable {
    public let keyboardInstanceID: UUID
    public let generation: Int

    public init(keyboardInstanceID: UUID, generation: Int) {
        self.keyboardInstanceID = keyboardInstanceID
        self.generation = generation
    }

    enum CodingKeys: String, CodingKey {
        case keyboardInstanceID = "keyboard_instance_id"
        case generation
    }
}

// MARK: - Payloads (keys fixed by docs/CONTRACTS.md)

/// keyboard → app, written append-only to `commands/<seq>-<uuid>.json`.
public struct CommandPayload: Codable, Sendable, Equatable {
    public let sequence: Int
    public let action: CommandAction

    public init(sequence: Int, action: CommandAction) {
        self.sequence = sequence
        self.action = action
    }
}

public enum CommandAction: String, Codable, Sendable {
    case start, stop, cancel
}

/// app → keyboard, written to `host-state.json`.
public struct HostStatePayload: Codable, Sendable, Equatable {
    public let hostSessionID: UUID
    public let generation: Int
    public let state: HostState
    public let heartbeatAt: Date
    public let canCapture: Bool

    public init(hostSessionID: UUID, generation: Int, state: HostState, heartbeatAt: Date, canCapture: Bool) {
        self.hostSessionID = hostSessionID
        self.generation = generation
        self.state = state
        self.heartbeatAt = heartbeatAt
        self.canCapture = canCapture
    }

    enum CodingKeys: String, CodingKey {
        case hostSessionID = "host_session_id"
        case generation
        case state
        case heartbeatAt = "heartbeat_at"
        case canCapture = "can_capture"
    }
}

public enum HostState: String, Codable, Sendable {
    case foregroundReady = "foreground_ready"
    case backgroundReady = "background_ready"
    case recording
    case interrupted
    case expired
}

/// keyboard → app, written to `keyboard-state.json` (Phase 3B, additive).
///
/// It exists for one question the container app genuinely cannot answer about itself:
/// whether the keyboard is installed and has Full Access. `UIInputViewController.hasFullAccess`
/// is only readable from inside the extension, so the keyboard writes the answer down and
/// the app reads it to decide whether to show the "Finish setup" card. A missing or stale
/// file means "not set up yet" — which is the safe direction, because the cost of showing
/// the card once too often is a glance, and the cost of hiding it is a dead end.
public struct KeyboardStatePayload: Codable, Sendable, Equatable {
    public let hasFullAccess: Bool
    public let appGroupUsable: Bool
    /// Whether the token was actually readable from the extension. This is the one thing
    /// that proves the shared Keychain access group survived signing, and it is the
    /// difference between "not paired" and "paired, but the keyboard cannot see it".
    public let canReadCredentials: Bool
    public let seenAt: Date
    /// Recording-plus-upload footprint, so the extension memory gate can be re-measured
    /// from the app rather than by reading a keyboard's status line out loud.
    public let memoryUsedMB: Double
    public let memoryAvailableMB: Double

    public init(
        hasFullAccess: Bool, appGroupUsable: Bool, canReadCredentials: Bool,
        seenAt: Date, memoryUsedMB: Double, memoryAvailableMB: Double
    ) {
        self.hasFullAccess = hasFullAccess
        self.appGroupUsable = appGroupUsable
        self.canReadCredentials = canReadCredentials
        self.seenAt = seenAt
        self.memoryUsedMB = memoryUsedMB
        self.memoryAvailableMB = memoryAvailableMB
    }

    enum CodingKeys: String, CodingKey {
        case hasFullAccess = "has_full_access"
        case appGroupUsable = "app_group_usable"
        case canReadCredentials = "can_read_credentials"
        case seenAt = "seen_at"
        case memoryUsedMB = "memory_used_mb"
        case memoryAvailableMB = "memory_available_mb"
    }
}

/// app → keyboard, written to `results/<request_id>.json`.
public struct ResultPayload: Codable, Sendable, Equatable {
    public let state: String
    public let text: String?
    public let isPolished: Bool
    public let source: String
    public let errorCode: String?

    public init(state: String, text: String?, isPolished: Bool, source: String, errorCode: String?) {
        self.state = state
        self.text = text
        self.isPolished = isPolished
        self.source = source
        self.errorCode = errorCode
    }

    enum CodingKeys: String, CodingKey {
        case state
        case text
        case isPolished = "is_polished"
        case source
        case errorCode = "error_code"
    }
}

/// keyboard → app, written to `acks/<request_id>.json`.
public struct AckPayload: Codable, Sendable, Equatable {
    public let outcome: AckOutcome
    public let at: Date

    public init(outcome: AckOutcome, at: Date) {
        self.outcome = outcome
        self.at = at
    }
}

public enum AckOutcome: String, Codable, Sendable {
    case inserted, copied, dismissed
}

// MARK: - Coding

public enum ContractCoding {
    /// The contract writes `"2026-07-29T15:32:11Z"` — ISO 8601, no fractional seconds.
    /// Decoding also accepts fractional seconds so a future writer can add them without
    /// breaking older readers; encoding never emits them.
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(iso8601.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let date = iso8601.date(from: text) ?? iso8601Fractional.date(from: text) {
                return date
            }
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Not an ISO 8601 UTC timestamp: \(text)")
            )
        }
        return decoder
    }()

    nonisolated(unsafe) private static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    nonisolated(unsafe) private static let iso8601Fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}
