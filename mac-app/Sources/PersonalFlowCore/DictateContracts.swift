import Foundation

/// Swift mirror of `POST /api/dictate` from docs/CONTRACTS.md (frozen v1).
///
/// The golden fixtures in `contracts/fixtures/` are the canon; these types exist to match
/// them, never the other way round. `ContractDecodingTests` decodes the real fixture files
/// — so if the daemon changes shape and the fixture follows, this build fails loudly
/// instead of a dictation quietly turning into an error at Anthony's keyboard.
public struct DictateResponse: Codable, Sendable, Equatable {
    /// Echoed back by the daemon. The client REJECTS a response whose id is not the one it
    /// sent (stale-result rejection) rather than pasting someone else's text.
    public let requestID: UUID
    /// What gets pasted. Already vocab-corrected and newline-converted by the daemon.
    public let text: String
    /// Raw ASR output, kept for history/diffing. Never pasted.
    public let rawText: String
    public let polished: Bool
    /// Non-nil exactly when `polished == false`.
    public let polishSkippedReason: PolishSkippedReason?
    public let asrModel: String
    /// Null when polish was skipped — the contract says so explicitly.
    public let polishModel: String?
    public let timingsMS: DictateTimings
    public let historyID: Int

    public init(
        requestID: UUID,
        text: String,
        rawText: String,
        polished: Bool,
        polishSkippedReason: PolishSkippedReason?,
        asrModel: String,
        polishModel: String?,
        timingsMS: DictateTimings,
        historyID: Int
    ) {
        self.requestID = requestID
        self.text = text
        self.rawText = rawText
        self.polished = polished
        self.polishSkippedReason = polishSkippedReason
        self.asrModel = asrModel
        self.polishModel = polishModel
        self.timingsMS = timingsMS
        self.historyID = historyID
    }

    enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case text
        case rawText = "raw_text"
        case polished
        case polishSkippedReason = "polish_skipped_reason"
        case asrModel = "asr_model"
        case polishModel = "polish_model"
        case timingsMS = "timings_ms"
        case historyID = "history_id"
    }

    /// Written by hand rather than synthesised because Swift's default encoder DROPS nil
    /// keys, while the golden fixture spells `"polish_skipped_reason": null` out. A
    /// round-trip test that silently lost the key would stop catching a renamed field.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(requestID, forKey: .requestID)
        try container.encode(text, forKey: .text)
        try container.encode(rawText, forKey: .rawText)
        try container.encode(polished, forKey: .polished)
        if let polishSkippedReason {
            try container.encode(polishSkippedReason, forKey: .polishSkippedReason)
        } else {
            try container.encodeNil(forKey: .polishSkippedReason)
        }
        try container.encode(asrModel, forKey: .asrModel)
        if let polishModel {
            try container.encode(polishModel, forKey: .polishModel)
        } else {
            try container.encodeNil(forKey: .polishModel)
        }
        try container.encode(timingsMS, forKey: .timingsMS)
        try container.encode(historyID, forKey: .historyID)
    }
}

/// The contract's closed list: `null | deadline | disabled | too_short | worker_error`.
/// Deliberately a closed enum — an unknown reason means the daemon changed the contract,
/// and that must fail a test rather than be shrugged off at runtime.
public enum PolishSkippedReason: String, Codable, Sendable, Equatable {
    case deadline
    case disabled
    case tooShort = "too_short"
    case workerError = "worker_error"
}

/// `timings_ms` — every stage in milliseconds. All five are required by the contract;
/// a stage that did not run reports 0, it does not omit the key. (Coordination note for
/// the daemon: emitting `null` here would break decoding on purpose, not by accident.)
public struct DictateTimings: Codable, Sendable, Equatable {
    public let queueWait: Int
    public let asr: Int
    public let vocab: Int
    public let polish: Int
    public let total: Int

    public init(queueWait: Int, asr: Int, vocab: Int, polish: Int, total: Int) {
        self.queueWait = queueWait
        self.asr = asr
        self.vocab = vocab
        self.polish = polish
        self.total = total
    }

    enum CodingKeys: String, CodingKey {
        case queueWait = "queue_wait"
        case asr
        case vocab
        case polish
        case total
    }
}

// MARK: - Error body

/// Every non-200 body: `{"error": {code, message, request_id, retryable, user_action}}`.
public struct APIErrorBody: Codable, Sendable, Equatable {
    public let error: APIError

    public init(error: APIError) {
        self.error = error
    }
}

public struct APIError: Codable, Sendable, Equatable {
    public let code: ErrorCode
    /// Plain-language sentence shown to Anthony. Never logged (it can quote his audio).
    public let message: String
    /// Optional in Swift only because a request rejected before parsing (`invalid_request`)
    /// may have no id to echo. Every id-bearing failure carries one.
    public let requestID: UUID?
    public let retryable: Bool
    public let userAction: String

    public init(code: ErrorCode, message: String, requestID: UUID?, retryable: Bool, userAction: String) {
        self.code = code
        self.message = message
        self.requestID = requestID
        self.retryable = retryable
        self.userAction = userAction
    }

    enum CodingKeys: String, CodingKey {
        case code
        case message
        case requestID = "request_id"
        case retryable
        case userAction = "user_action"
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(code, forKey: .code)
        try container.encode(message, forKey: .message)
        if let requestID {
            try container.encode(requestID, forKey: .requestID)
        } else {
            try container.encodeNil(forKey: .requestID)
        }
        try container.encode(retryable, forKey: .retryable)
        try container.encode(userAction, forKey: .userAction)
    }
}
