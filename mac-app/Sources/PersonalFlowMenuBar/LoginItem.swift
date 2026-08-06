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

    /// True when macOS knows nothing about this bundle (unsigned / not installed).
    static var isAvailable: Bool {
        SMAppService.mainApp.status != .notFound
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
            // The one case worth naming: macOS parks the request in Login Items and waits
            // for Anthony to allow it.
            return "macOS needs you to allow Personal Flow in System Settings → General → Login Items."
        }
    }
}
