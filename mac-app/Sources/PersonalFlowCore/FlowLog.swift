import Foundation
import os

/// Logging with the privacy rule built into the API shape. Entries use `notice`, which macOS
/// keeps on disk, so a problem can still be explained hours later.
///
/// Logs carry request IDs and error codes, never transcript text, tokens or clipboard
/// contents. So there is deliberately no `log(_ message: String)`
/// that takes free text: every entry is a fixed event name plus a request id, an error
/// code, and integers. If a future change needs to log something new, it has to add a typed
/// parameter here — which is exactly the moment to notice it would leak.
public enum FlowLog {
    private static let logger = Logger(subsystem: "com.anthony.personal-flow-menubar", category: "dictation")

    /// A lifecycle event. `event` must be a compile-time constant, never interpolated text.
    public static func event(_ event: StaticString, requestID: UUID? = nil) {
        logger.notice("\(String(describing: event), privacy: .public) id=\(shortID(requestID), privacy: .public)")
    }

    public static func failure(_ event: StaticString, code: ErrorCode, requestID: UUID? = nil) {
        logger.error("""
        \(String(describing: event), privacy: .public) \
        code=\(code.rawValue, privacy: .public) id=\(shortID(requestID), privacy: .public)
        """)
    }

    /// The Accessibility role that had the focus. An app chooses its own role names, so only a role on one of
    /// `PasteTarget`'s two fixed lists is written. Anything else logs nothing.
    public static func role(_ event: StaticString, requestID: UUID?, role: String?) {
        guard let role = PasteTarget.loggedRole(role) else { return }
        logger.notice("""
        \(String(describing: event), privacy: .public) \
        id=\(shortID(requestID), privacy: .public) role=\(role, privacy: .public)
        """)
    }

    /// Measurements only: durations, byte counts, item counts.
    public static func measurement(_ event: StaticString, requestID: UUID? = nil, value: Int) {
        logger.notice("""
        \(String(describing: event), privacy: .public) \
        id=\(shortID(requestID), privacy: .public) value=\(value, privacy: .public)
        """)
    }

    /// Bundle identifiers are app names, not user content, and "it pasted into the wrong
    /// app" is undiagnosable without them.
    public static func paste(_ event: StaticString, requestID: UUID?, bundleID: String?, characters: Int) {
        logger.notice("""
        \(String(describing: event), privacy: .public) \
        id=\(shortID(requestID), privacy: .public) \
        app=\(bundleID ?? "none", privacy: .public) chars=\(characters, privacy: .public)
        """)
    }

    /// Short identifier for matching events within one request.
    private static func shortID(_ requestID: UUID?) -> String {
        guard let requestID else { return "-" }
        return String(requestID.uuidString.prefix(8))
    }
}
