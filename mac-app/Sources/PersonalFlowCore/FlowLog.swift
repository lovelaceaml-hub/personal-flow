import Foundation
import os

/// Logging with the contract's privacy rule built into the API shape.
///
/// docs/CONTRACTS.md: "Logs carry request IDs and error codes — never transcript text,
/// tokens, or clipboard contents." So there is deliberately no `log(_ message: String)`
/// that takes free text: every entry is a fixed event name plus a request id, an error
/// code, and integers. If a future change needs to log something new, it has to add a typed
/// parameter here — which is exactly the moment to notice it would leak.
public enum FlowLog {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? ClientProfile.productionBundleID,
        category: "dictation"
    )

    /// A lifecycle event. `event` must be a compile-time constant, never interpolated text.
    public static func event(_ event: StaticString, requestID: UUID? = nil) {
        logger.info("\(String(describing: event), privacy: .public) id=\(shortID(requestID), privacy: .public)")
    }

    public static func failure(_ event: StaticString, code: ErrorCode, requestID: UUID? = nil) {
        logger.error("""
        \(String(describing: event), privacy: .public) \
        code=\(code.rawValue, privacy: .public) id=\(shortID(requestID), privacy: .public)
        """)
    }

    /// Measurements only: durations, byte counts, item counts.
    public static func measurement(_ event: StaticString, requestID: UUID? = nil, value: Int) {
        logger.info("""
        \(String(describing: event), privacy: .public) \
        id=\(shortID(requestID), privacy: .public) value=\(value, privacy: .public)
        """)
    }

    /// Bundle identifiers are app names, not user content, and "it pasted into the wrong
    /// app" is undiagnosable without them.
    public static func paste(_ event: StaticString, requestID: UUID?, bundleID: String?, characters: Int) {
        logger.info("""
        \(String(describing: event), privacy: .public) \
        id=\(shortID(requestID), privacy: .public) \
        app=\(bundleID ?? "none", privacy: .public) chars=\(characters, privacy: .public)
        """)
    }

    /// First 8 characters — enough to correlate with the daemon's log, short enough to read.
    private static func shortID(_ requestID: UUID?) -> String {
        guard let requestID else { return "-" }
        return String(requestID.uuidString.prefix(8))
    }
}
