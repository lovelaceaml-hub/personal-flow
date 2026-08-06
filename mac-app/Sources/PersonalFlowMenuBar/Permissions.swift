import AppKit
import AVFoundation
import PersonalFlowCore

/// The two grants Personal Flow cannot work without, and the exact panes that fix them.
///
/// PLAN.md guardrail: "explicit missing-permission menu state". Guessing is not allowed —
/// the app asks the system every couple of seconds and says plainly which one is missing.
enum Permissions {

    static func microphoneGranted() -> Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
    }

    static func microphoneUndetermined() -> Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
    }

    /// Triggers the system prompt the FIRST time only; after that macOS silently says no and
    /// the menu has to send him to System Settings instead.
    static func requestMicrophone(_ completion: @escaping @Sendable (Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .audio, completionHandler: completion)
    }

    /// Accessibility is what lets the app watch the hotkey and synthesise Cmd+V.
    static func accessibilityGranted() -> Bool {
        AXIsProcessTrusted()
    }

    static func current() -> PermissionState {
        PermissionState(microphoneGranted: microphoneGranted(), accessibilityGranted: accessibilityGranted())
    }

    static func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    private static func open(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}
