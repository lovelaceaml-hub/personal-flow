import AppKit
import PersonalFlowContracts
import PersonalFlowCore
import SwiftUI

/// The mouse buttons or shortcuts that dictate and control the Mac, and a line that shows what arrives from it.
struct ClickTriggerRows: View {
    @Bindable var model: HubModel
    @State private var choosing: ClickPurpose?
    @State private var monitor: Any?
    @State private var refusal: (purpose: ClickPurpose, words: String)?
    @State private var testing = false
    @State private var received: String?

    var body: some View {
        Group {
            ForEach(ClickPurpose.allCases, id: \.self) { purpose in
                row(purpose)
                if let problem = problem(purpose) {
                    Text(problem).font(.caption).foregroundStyle(FlowTheme.attention)
                }
            }
            LabeledContent {
                HStack(spacing: 8) {
                    if testing { Text(received ?? "Press one now").foregroundStyle(.secondary).monospacedDigit() }
                    Button(testing ? "Done" : "Test") { testing ? stopTesting() : startTesting() }
                        .disabled(choosing != nil || model.hotkeysPaused)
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

    private func row(_ purpose: ClickPurpose) -> some View {
        let trigger = model.bindings.trigger(for: purpose)
        return LabeledContent {
            if choosing == purpose {
                HStack(spacing: 8) {
                    Text("Press a button or shortcut").foregroundStyle(.secondary)
                    Button("Cancel") { stopChoosing() }
                }
            } else {
                Menu(trigger?.displayName ?? "Off") {
                    Button("Off") { choose(nil, purpose) }
                    if purpose == .dictate {
                        Button(ClickTrigger.middleButton.displayName) { choose(.middleButton, purpose) }
                    }
                    Divider()
                    Button("Other Button or Shortcut…") { startChoosing(purpose) }
                }
                .fixedSize()
                .disabled(choosing != nil)
                .accessibilityLabel(Self.title(purpose))
                .accessibilityValue(trigger?.displayName ?? "Off")
            }
        } label: {
            Text(Self.title(purpose))
            Text(explanation(purpose, trigger))
        }
    }

    private static func title(_ purpose: ClickPurpose) -> String {
        switch purpose {
        case .dictate: "Click to dictate"
        case .control: "Control the Mac"
        }
    }

    private func explanation(_ purpose: ClickPurpose, _ trigger: ClickTrigger?) -> String {
        guard purpose == .dictate else {
            let words = "Say one command, such as “open Notes”."
            return model.bindings.clickToDictate == nil ? words : words + " A double click of the button above does the same."
        }
        guard let trigger else { return "A mouse button, or a shortcut sent by Logi Options+." }
        let words = "Click to start and stop, or hold it while you talk."
        if case .mouse = trigger { return words + " Hold left Option for an ordinary click." }
        return words
    }

    private func problem(_ purpose: ClickPurpose) -> String? {
        if let refusal, refusal.purpose == purpose { return refusal.words }
        guard model.takenShortcuts.contains(purpose), let trigger = model.bindings.trigger(for: purpose) else { return nil }
        return "\(trigger.displayName) does not work now, because another app uses it. Choose another."
    }

    private func choose(_ trigger: ClickTrigger?, _ purpose: ClickPurpose) {
        refusal = model.setClickTrigger(trigger, for: purpose).map { (purpose, $0) }
    }

    /// The triggers have to stop a recording that is running, so they are not taken away from it.
    private func mayTakeTriggers(_ purpose: ClickPurpose) -> Bool {
        let isFree = model.canCheckMicrophone?() ?? true
        refusal = isFree ? nil : (purpose, "Finish the recording first.")
        return isFree
    }

    private func startChoosing(_ purpose: ClickPurpose) {
        stopTesting()
        guard mayTakeTriggers(purpose) else { return }
        choosing = purpose
        model.onChoosingTrigger?(true)
        // Local, so it only sees what is pressed while this window is in front.
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseDown]) { event in
            MainActor.assumeIsolated { pressed(event) }
            return nil
        }
    }

    private func pressed(_ event: NSEvent) {
        guard let purpose = choosing else { return }
        let choice: ClickTrigger
        if event.type == .otherMouseDown {
            choice = .mouse(event.buttonNumber)
        } else {
            guard !event.isARepeat else { return }
            let chord = KeyChord(event: event)
            guard chord != KeyChord(keyCode: KeyCodes.escape) else { stopChoosing(); return }
            choice = .keys(chord)
        }
        choose(.some(choice), purpose)
        // A refused one leaves the field open for the next try.
        if refusal == nil { stopChoosing() }
    }

    private func stopChoosing() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard choosing != nil else { return }
        choosing = nil
        model.onChoosingTrigger?(false)
    }

    private func startTesting() {
        guard mayTakeTriggers(.control) else { return }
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
