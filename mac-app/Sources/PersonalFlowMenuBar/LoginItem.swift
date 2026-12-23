import Foundation
import PersonalFlowCore
import ServiceManagement

/// Start-at-login via `SMAppService`.
///
/// Only works for a signed, installed bundle.
enum LoginItem {

    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    /// - Returns: nil on success, or a plain reason to show.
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
