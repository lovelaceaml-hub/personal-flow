import AppKit
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI

/// The mouse button or shortcut that dictates by clicking, and a line that shows what arrives from it.
struct ClickTriggerRows: View {
    @Bindable var model: HubModel
    @State private var choosing = false
    @State private var monitor: Any?
    @State private var refusal: String?
    @State private var testing = false
    @State private var received: String?

    private var trigger: ClickTrigger? { model.bindings.clickToDictate }

    var body: some View {
        Group {
            LabeledContent {
                if choosing {
                    HStack(spacing: 8) {
                        Text("Press a button or shortcut").foregroundStyle(.secondary)
                        Button("Cancel") { stopChoosing() }
                    }
                } else {
                    Menu(trigger?.displayName ?? "Off") {
                        Button("Off") { choose(nil) }
                        Button(ClickTrigger.middleButton.displayName) { choose(.middleButton) }
                        Divider()
                        Button("Other Button or Shortcut…") { startChoosing() }
                    }
                    .fixedSize()
                    .accessibilityLabel("Click to dictate")
                    .accessibilityValue(trigger?.displayName ?? "Off")
                }
            } label: {
                Text("Click to dictate")
                Text(explanation)
            }
            if let problem {
                Text(problem).font(.caption).foregroundStyle(FlowTheme.attention)
            }
            LabeledContent {
                HStack(spacing: 8) {
                    if testing { Text(received ?? "Press one now").foregroundStyle(.secondary).monospacedDigit() }
                    Button(testing ? "Done" : "Test") { testing ? stopTesting() : startTesting() }
                        .disabled(choosing || model.hotkeysPaused)
                }
            } label: {
                Text("Test the keys and button")
                if testing { Text("Nothing is recorded while you test.") }
            }
        }
        .onDisappear(perform: stopAll)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stopAll() }
        // The window is kept when it closes, so the rows do not disappear.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { note in
            // Not when a menu closes, which has a window of its own.
            if (note.object as? NSWindow)?.styleMask.contains(.titled) == true { stopAll() }
        }
    }

    private var explanation: String {
        guard let trigger else { return "A mouse button, or a shortcut sent by Logi Options+." }
        let words = "Click to start and stop, or hold it while you talk. A double click cancels."
        if case .mouse = trigger { return words + " Hold left Option for an ordinary click." }
        return words
    }

    private var problem: String? {
        if let refusal { return refusal }
        guard model.clickShortcutTaken, let trigger else { return nil }
        return "\(trigger.displayName) does not work now, because another app uses it. Choose another."
    }

    private func choose(_ trigger: ClickTrigger?) { refusal = model.setClickTrigger(trigger) }

    /// The triggers have to stop a recording that is running, so they are not taken away from it.
    private func mayTakeTriggers() -> Bool {
        let isFree = model.canCheckMicrophone?() ?? true
        refusal = isFree ? nil : "Finish the recording first."
        return isFree
    }

    private func startChoosing() {
        stopTesting()
        guard mayTakeTriggers() else { return }
        choosing = true
        model.onChoosingTrigger?(true)
        // Local, so it only sees what is pressed while this window is in front.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseDown]) { event in
            MainActor.assumeIsolated { pressed(event) }
            return nil
        }
    }

    private func pressed(_ event: NSEvent) {
        let choice: ClickTrigger
        if event.type == .otherMouseDown {
            choice = .mouse(event.buttonNumber)
        } else {
            guard !event.isARepeat else { return }
            let chord = KeyChord(event: event)
            guard chord != KeyChord(keyCode: KeyCodes.escape) else { stopChoosing(); return }
            choice = .keys(chord)
        }
        refusal = model.setClickTrigger(choice)
        // A refused one leaves the field open for the next try.
        if refusal == nil { stopChoosing() }
    }

    private func stopChoosing() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard choosing else { return }
        choosing = false
        model.onChoosingTrigger?(false)
    }

    private func startTesting() {
        guard mayTakeTriggers() else { return }
        received = nil
        testing = true
        model.onTestingTriggers? { received = $0 }
    }

    private func stopTesting() {
        guard testing else { return }
        testing = false
        model.onTestingTriggers?(nil)
    }

    private func stopAll() {
        stopChoosing()
        stopTesting()
    }
}
