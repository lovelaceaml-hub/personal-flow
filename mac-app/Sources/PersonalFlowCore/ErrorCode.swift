import Foundation
import struct PersonalFlowContracts.CloudError

/// Stable local failure identifiers, with raw-value decoding for older records.
public struct ErrorCode: RawRepresentable, Codable, Sendable, Equatable, Hashable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }

    public static let audioCorrupt = ErrorCode("audio_corrupt")
    public static let microphoneDenied = ErrorCode("microphone_denied")
    public static let accessibilityDenied = ErrorCode("accessibility_denied")
    public static let asrFailure = ErrorCode("asr_failure")
    public static let busyTimeout = ErrorCode("busy_timeout")
    public static let cancelled = ErrorCode("cancelled")
    public static let staleRequest = ErrorCode("stale_request")
    public static let secureInputActive = ErrorCode("secure_input_active")
    public static let pasteboardChanged = ErrorCode("pasteboard_changed")
    public static let commandRejected = ErrorCode("command_rejected")
    public static let installFailed = ErrorCode("install_failed")
}

/// A failure the Mac app can display and act on.
public struct DictationError: Error, Equatable, Sendable {
    public let code: ErrorCode
    /// User-visible message. Do not log it because it can contain dictated text.
    public let message: String
    public let requestID: UUID?
    public let retryable: Bool

    public init(code: ErrorCode, message: String, requestID: UUID?, retryable: Bool) {
        self.code = code
        self.message = message
        self.requestID = requestID
        self.retryable = retryable
    }

    // MARK: Locally generated failures

    /// Dictation and voice edits must both respect the provider's retry policy.
    /// Provider error codes are local identifiers. Keep the message out of logs.
    public static func processingFailure(_ error: Error, requestID: UUID) -> DictationError {
        let cloud = error as? CloudError
        return DictationError(
            code: cloud.map { ErrorCode($0.code) } ?? .asrFailure,
            message: cloud?.message ?? error.localizedDescription,
            requestID: requestID,
            retryable: cloud?.retryable ?? true
        )
    }

    public static func staleResponse(requestID: UUID?) -> DictationError {
        DictationError(
            code: .staleRequest,
            message: "The answer that came back belonged to a different dictation.",
            requestID: requestID,
            retryable: true
        )
    }

    public static func microphoneDenied() -> DictationError {
        DictationError(
            code: .microphoneDenied,
            message: "Turn on Microphone access to dictate.",
            requestID: nil,
            retryable: false
        )
    }

    public static func accessibilityDenied() -> DictationError {
        DictationError(
            code: .accessibilityDenied,
            message: "Turn on Accessibility access to use the dictation key.",
            requestID: nil,
            retryable: false
        )
    }
}
