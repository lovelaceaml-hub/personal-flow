import AppKit
import PersonalFlowCore

/// Watches the three keys Personal Flow cares about, using the CGEventTap mechanism proven
/// on this Mac in Phase 0A (`spikes/macspike/spike-log.txt`).
///
/// The tap is `.listenOnly`: it never swallows a keystroke. That is deliberate — every
/// binding is a bare modifier (Right Command, Right Option) or Esc, none of which types a
/// character, so there is nothing to suppress and no way for a bug here to eat Anthony's
/// input in another app.
@MainActor
final class HotkeyManager {

    enum Action {
        case dictateDown
        case dictateUp
        case cancel
        case pasteLast
        /// Right ⌥ pressed. Whether this becomes Command Mode depends on how long it is
        /// held, which `CommandStateMachine` decides — this is only the raw press.
        case commandDown
        case commandUp
    }

    /// Called on the main thread with a monotonic timestamp.
    var onAction: ((Action, Timestamp) -> Void)?

    private let bindings: HotkeyBindings
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var dictateKeyDown = false
    private var commandKeyDown = false
    private var pasteLastDetector: DoubleTapDetector

    /// Device-dependent modifier bits (IOKit's `NX_DEVICE*` masks). `CGEventFlags` alone only
    /// says "some command key is down", which reports the wrong thing when the LEFT command
    /// key is also held — these bits name the exact physical key.
    private enum DeviceFlag {
        static let rightCommand: UInt64 = 0x0000_0010
        static let rightOption: UInt64 = 0x0000_0040
    }

    init(bindings: HotkeyBindings = .default, timing: DictationTiming = .default) {
        self.bindings = bindings
        self.pasteLastDetector = DoubleTapDetector(
            holdThreshold: timing.holdThreshold, window: timing.tapWindow
        )
    }

    var isRunning: Bool { tap != nil }

    /// - Returns: false when Accessibility has not been granted yet (the tap cannot be
    ///   created). The caller shows the missing-permission menu state and tries again later.
    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let context = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
                // The tap fires on the run loop this source was added to — the main thread —
                // so hopping to MainActor here is an assertion, not a thread change.
                MainActor.assumeIsolated {
                    manager.handle(type: type, event: event)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: context
        ) else {
            FlowLog.failure("hotkey.tap_create_failed", code: .accessibilityDenied)
            return false
        }

        self.tap = tap
        runLoopSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        FlowLog.event("hotkey.tap_started")
        return true
    }

    func stop() {
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        }
        runLoopSource = nil
        tap = nil
    }

    /// Reconcile what we believe is held with what is actually held, and publish the
    /// key-ups we missed. Safe to call at any time; it does nothing when nothing changed.
    private func resyncModifiers() {
        let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
        let now = ProcessInfo.processInfo.systemUptime
        let dictateHeld = flags & DeviceFlag.rightCommand != 0
        let commandHeld = flags & DeviceFlag.rightOption != 0

        if dictateKeyDown && !dictateHeld {
            dictateKeyDown = false
            FlowLog.event("hotkey.resync_dictate_up")
            onAction?(.dictateUp, now)
        }
        if commandKeyDown && !commandHeld {
            commandKeyDown = false
            FlowLog.event("hotkey.resync_command_up")
            // Deliberately NOT fed to the double-tap detector: a release we only inferred
            // must not be able to paste anything.
            onAction?(.commandUp, now)
        }
    }

    private func handle(type: CGEventType, event: CGEvent) {
        // macOS disables a tap that ever takes too long to answer. Silently losing the
        // dictation key would look exactly like a broken app, so re-arm it immediately.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            FlowLog.event("hotkey.tap_reenabled")
            // A key-up that happened while the tap was off is gone for good. Before Phase 4
            // that cost a dictation; now it can also strand Command Mode in `.recording`
            // until its four-minute cap, and a busy Command Mode answers every Right ⌘ with
            // "finish the command first" — so a dropped event would take his daily
            // dictation with it. Ask the OS what is actually held instead of assuming.
            resyncModifiers()
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))

        switch type {
        case .keyDown where keyCode == bindings.cancel:
            onAction?(.cancel, now)

        case .flagsChanged where keyCode == bindings.dictate:
            let down = event.flags.rawValue & DeviceFlag.rightCommand != 0
            guard down != dictateKeyDown else { return } // ignore repeats
            dictateKeyDown = down
            onAction?(down ? .dictateDown : .dictateUp, now)

        case .flagsChanged where keyCode == bindings.pasteLast:
            // ONE physical key, two gestures. Double-tap Right ⌥ is paste-last (Phase 1);
            // HOLDING Right ⌥ is Command Mode (Phase 4). They coexist by construction —
            // `DoubleTapDetector` refuses to read a hold as the first half of a tap-tap,
            // and `CommandStateMachine` does nothing until the hold threshold passes. The
            // raw press is published either way and the two machines sort it out.
            let down = event.flags.rawValue & DeviceFlag.rightOption != 0
            guard down != commandKeyDown else { return }  // ignore repeats
            commandKeyDown = down
            onAction?(down ? .commandDown : .commandUp, now)
            if down {
                pasteLastDetector.keyDown(at: now)
            } else if pasteLastDetector.keyUp(at: now) {
                // Order matters: `.commandUp` above has already resolved the press as a
                // tap, so the command machine is idle by the time paste-last fires and one
                // press can never be both gestures.
                onAction?(.pasteLast, now)
            }

        default:
            break
        }
    }
}
