import Foundation

/// The error taxonomy from docs/CONTRACTS.md.
///
/// A `RawRepresentable` struct rather than a closed enum, on purpose: a daemon that grows
/// a new code must not make the Mac app fail to decode its own error message. Unknown
/// codes survive, display honestly, and are simply not retryable-by-name. Every code the
/// contract lists has a named constant below, and `ContractDecodingTests` asserts the full
/// list is present so a taxonomy edit cannot land here unnoticed.
public struct ErrorCode: RawRepresentable, Codable, Sendable, Equatable, Hashable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }

    // input/audio
    public static let invalidRequest = ErrorCode("invalid_request")
    public static let requestConflict = ErrorCode("request_conflict")
    public static let unsupportedAudio = ErrorCode("unsupported_audio")
    public static let audioCorrupt = ErrorCode("audio_corrupt")
    public static let audioTooLong = ErrorCode("audio_too_long")

    // permission
    public static let microphoneDenied = ErrorCode("microphone_denied")
    public static let accessibilityDenied = ErrorCode("accessibility_denied")
    public static let keyboardFullAccessOff = ErrorCode("keyboard_full_access_off")
    public static let appGroupUnavailable = ErrorCode("app_group_unavailable")

    // service
    public static let daemonUnreachable = ErrorCode("daemon_unreachable")
    public static let modelMissing = ErrorCode("model_missing")
    public static let ffmpegMissing = ErrorCode("ffmpeg_missing")
    public static let asrFailure = ErrorCode("asr_failure")
    public static let polishFailed = ErrorCode("polish_failed")
    public static let polishTimeout = ErrorCode("polish_timeout")
    public static let workerCrashed = ErrorCode("worker_crashed")
    public static let outOfMemory = ErrorCode("out_of_memory")
    public static let busyTimeout = ErrorCode("busy_timeout")

    // lifecycle
    public static let cancelled = ErrorCode("cancelled")
    public static let staleRequest = ErrorCode("stale_request")
    public static let queueExpired = ErrorCode("queue_expired")
    public static let sessionDead = ErrorCode("session_dead")
    public static let networkUnreachable = ErrorCode("network_unreachable")
    public static let secureInputActive = ErrorCode("secure_input_active")
    public static let pasteboardChanged = ErrorCode("pasteboard_changed")
    /// Phase 4. The guards refused the rewrite, so nothing was pasted and the selection is
    /// exactly as he left it. Retryable: rewording the instruction usually fixes it.
    public static let commandRejected = ErrorCode("command_rejected")
    /// Phase 4. He held the Command key with nothing selected.
    public static let noSelection = ErrorCode("no_selection")

    // auth/signing
    public static let unauthorized = ErrorCode("unauthorized")
    public static let pairingExpired = ErrorCode("pairing_expired")
    public static let profileExpiring = ErrorCode("profile_expiring")
    public static let profileExpired = ErrorCode("profile_expired")
    public static let installFailed = ErrorCode("install_failed")

    /// CLIENT-LOCAL, never sent over the wire and NOT part of contracts v1.
    ///
    /// The taxonomy has no code for "the daemon answered 200 with a body this client
    /// cannot parse", which is a real failure the contract's own rule ("malformed body →
    /// never paste") requires us to name. Rather than mislabel it as someone else's
    /// failure, the Mac app names it locally. Reported to the main session as a genuine
    /// gap between the plan and the frozen contract — NOT silently resolved.
    public static let invalidResponse = ErrorCode("invalid_response")

    /// Every code docs/CONTRACTS.md lists, in taxonomy order. Test-facing.
    public static let contractCodes: [ErrorCode] = [
        .invalidRequest, .requestConflict, .unsupportedAudio, .audioCorrupt, .audioTooLong,
        .microphoneDenied, .accessibilityDenied, .keyboardFullAccessOff, .appGroupUnavailable,
        .daemonUnreachable, .modelMissing, .ffmpegMissing, .asrFailure, .polishFailed,
        .polishTimeout, .workerCrashed, .outOfMemory, .busyTimeout,
        .cancelled, .staleRequest, .queueExpired, .sessionDead, .networkUnreachable,
        .secureInputActive, .pasteboardChanged, .commandRejected, .noSelection,
        .unauthorized, .pairingExpired, .profileExpiring, .profileExpired, .installFailed
    ]
}

/// What the Mac app shows and acts on. Built either from an `APIError` off the wire or
/// locally (permission refused, daemon unreachable, hard timeout).
public struct DictationError: Error, Equatable, Sendable {
    public let code: ErrorCode
    /// One plain sentence for Anthony. NEVER logged — a daemon message can quote his words.
    public let message: String
    public let requestID: UUID?
    public let retryable: Bool
    /// The one concrete next action, e.g. "Use Retry from the menu — the audio was kept."
    public let userAction: String

    public init(code: ErrorCode, message: String, requestID: UUID?, retryable: Bool, userAction: String) {
        self.code = code
        self.message = message
        self.requestID = requestID
        self.retryable = retryable
        self.userAction = userAction
    }

    public init(_ api: APIError, requestID fallbackRequestID: UUID? = nil) {
        self.init(
            code: api.code,
            message: api.message,
            requestID: api.requestID ?? fallbackRequestID,
            retryable: api.retryable,
            userAction: api.userAction
        )
    }

    // MARK: Locally generated failures

    public static func daemonUnreachable(requestID: UUID?) -> DictationError {
        DictationError(
            code: .daemonUnreachable,
            message: "Personal Flow could not reach the dictation service on this Mac.",
            requestID: requestID,
            retryable: true,
            userAction: "Your recording was saved. Try Retry from the menu in a moment."
        )
    }

    public static func hardTimeout(requestID: UUID?, seconds: Int) -> DictationError {
        DictationError(
            code: .busyTimeout,
            message: "The dictation service did not answer within \(seconds) seconds.",
            requestID: requestID,
            retryable: true,
            userAction: "Your recording was saved. Use Retry from the menu."
        )
    }

    public static func malformedResponse(requestID: UUID?) -> DictationError {
        DictationError(
            code: .invalidResponse,
            message: "The dictation service sent an answer Personal Flow could not read.",
            requestID: requestID,
            retryable: true,
            userAction: "Your recording was saved. Use Retry from the menu."
        )
    }

    public static func staleResponse(requestID: UUID?) -> DictationError {
        DictationError(
            code: .staleRequest,
            message: "The answer that came back belonged to a different dictation.",
            requestID: requestID,
            retryable: true,
            userAction: "Your recording was saved. Use Retry from the menu."
        )
    }

    public static func microphoneDenied() -> DictationError {
        DictationError(
            code: .microphoneDenied,
            message: "Personal Flow does not have permission to use the microphone.",
            requestID: nil,
            retryable: false,
            userAction: "Open the menu → Permissions → Microphone and turn Personal Flow on."
        )
    }

    public static func accessibilityDenied() -> DictationError {
        DictationError(
            code: .accessibilityDenied,
            message: "Personal Flow needs Accessibility access to watch the dictation key and paste.",
            requestID: nil,
            retryable: false,
            userAction: "Open the menu → Permissions → Accessibility and add Personal Flow."
        )
    }

    public static func audioCaptureFailed(requestID: UUID?, detail: String) -> DictationError {
        DictationError(
            code: .audioCorrupt,
            message: "The recording could not be saved (\(detail)).",
            requestID: requestID,
            retryable: false,
            userAction: "Try dictating again. If it keeps happening, check the input device."
        )
    }
}
