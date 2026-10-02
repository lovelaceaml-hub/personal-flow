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

    /// The raw status, in words. Shown in the menu because "permission missing" with no
    /// further detail is undiagnosable — and this exact ambiguity cost a debugging session
    /// on 2026-08-05, when the app said the microphone was missing while macOS had no
    /// record of it either way.
    static func microphoneStatusText() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "granted"
        case .notDetermined: return "never asked"
        case .denied: return "denied"
        case .restricted: return "blocked by policy"
        @unknown default: return "unknown"
        }
    }

    static func microphoneStatusCode() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "restricted"
        }
    }

    /// Triggers the system prompt the FIRST time only; after that macOS silently says no and
    /// the menu has to send him to System Settings instead.
    ///
    /// **The app is activated first, and that is load-bearing.** Personal Flow is an
    /// `LSUIElement` agent with no windows, and macOS routinely defers or drops a TCC
    /// prompt from an app that is not frontmost — especially a second prompt fired right
    /// behind another one. The symptom is brutal to diagnose: no prompt ever appears, no
    /// TCC record is written, and the app is therefore absent from the System Settings
    /// list, so there is nothing to switch on. Activating makes the prompt reliable.
    /// `@MainActor` because it activates the app, and AppKit activation is main-actor work.
    /// Phase 0B's hardware crash came from exactly this kind of isolation being left
    /// implicit — see docs/HANDOFF.md.
    @MainActor
    static func requestMicrophone(_ completion: @escaping @Sendable (Bool) -> Void) {
        NSApp.activate(ignoringOtherApps: true)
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
