import Foundation
import PersonalFlowCore
import ServiceManagement

/// Start-at-login via `SMAppService`.
///
/// Only works for a real, signed, installed bundle — running from `swift run` reports
/// `.notFound`, which the menu shows honestly rather than pretending the toggle worked.
enum LoginItem {

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// Deliberately always true. A greyed-out toggle is a dead end: it tells Anthony
    /// something is wrong and gives him no way to find out what. The item stays clickable
    /// and `setEnabled` reports the real reason instead (2026-08-05 — the toggle was grey
    /// with no explanation and no way forward).
    static var isAvailable: Bool { true }

    /// The raw status, in words, shown in the menu so this is never a mystery.
    static var statusText: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "on"
        case .notRegistered: return "off"
        case .requiresApproval: return "needs your approval"
        case .notFound: return "macOS can't see this app"
        @unknown default: return "unknown"
        }
    }

    static var statusCode: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "enabled"
        case .notRegistered: return "notRegistered"
        case .requiresApproval: return "requiresApproval"
        case .notFound: return "notFound"
        @unknown default: return "notFound"
        }
    }

    /// Quality-parity is never allowed to remain registered at login. This is intentionally
    /// separate from `setEnabled` so the quality-parity path can prove it never calls the
    /// production toggle helper.
    @discardableResult
    static func unregisterAtQualityParityLaunch() -> Bool {
        do {
            try SMAppService.mainApp.unregister()
            FlowLog.event("loginitem.quality_parity_unregistered")
            return true
        } catch {
            FlowLog.failure("loginitem.quality_parity_unregister_failed", code: .installFailed)
            return false
        }
    }

    /// - Returns: nil on success, or a plain-language reason to show in the menu.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> String? {
        do {
            if enabled {
                try SMAppService.mainApp.register()
                FlowLog.event("loginitem.registered")
            } else {
                try SMAppService.mainApp.unregister()
                FlowLog.event("loginitem.unregistered")
            }
            return nil
        } catch {
            FlowLog.failure("loginitem.failed", code: .installFailed)
            switch SMAppService.mainApp.status {
            case .requiresApproval:
                return "Allow Personal Flow in System Settings → General → Login Items."
            case .notFound:
                // Launch Services does not recognise the bundle. Almost always means the
                // running copy is not the installed one in /Applications.
                return "macOS can't see this app. Quit it, then open /Applications/Personal Flow.app."
            default:
                return "Couldn't change the login setting. Add Personal Flow by hand in "
                    + "System Settings → General → Login Items."
            }
        }
    }
}
