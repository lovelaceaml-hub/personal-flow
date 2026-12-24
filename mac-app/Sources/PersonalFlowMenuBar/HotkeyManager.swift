import AppKit
import Carbon.HIToolbox
import PersonalFlowCore

@MainActor
final class HotkeyManager {

    enum Action {
        case dictateDown
        case dictateUp
        case dictateChord
        case cancel
        case pasteLast
        case commandDown
        case commandUp
        case commandChord
        /// The command key was tapped once, with nothing before, during or after it.
        case commandTapped
    }

    var onAction: ((Action, Timestamp) -> Void)?
    var onTypingBoundary: ((Bool) -> Void)?
    var onPointerDown: (() -> Void)?

    private var bindings: HotkeyBindings
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var lastTypingTime: TimeInterval?
    private var dictateKeyDown = false
    private var commandKeyDown = false
    private var gestures: CommandKeyGestures
    private var singleTapWait: Task<Void, Never>?
    var isPaused = false {
        didSet {
            if isPaused { releaseHeldKeys() }
        }
    }

    private enum DeviceFlag {
        static let fnGlobe: UInt64 = CGEventFlags.maskSecondaryFn.rawValue
        static let rightCommand: UInt64 = 0x0000_0010
        static let rightOption: UInt64 = 0x0000_0040
        static let rightControl: UInt64 = 0x0000_2000
        static let rightShift: UInt64 = 0x0000_0004
    }

    private static let ticksToNanoseconds: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(max(1, info.denom))
    }()

    init(bindings: HotkeyBindings = .default, timing: DictationTiming = .default) {
        self.bindings = bindings
        self.gestures = CommandKeyGestures(holdThreshold: timing.holdThreshold, window: timing.tapWindow)
    }

    func updateBindings(_ newBindings: HotkeyBindings) {
        // The old key's release would no longer be recognised, leaving a recording running.
        releaseHeldKeys()
        bindings = newBindings
    }

    private func releaseHeldKeys() {
        notASingleTap()
        let now = ProcessInfo.processInfo.systemUptime
        if dictateKeyDown {
            dictateKeyDown = false
            onAction?(.dictateUp, now)
        }
        if commandKeyDown {
            commandKeyDown = false
            onAction?(.commandUp, now)
        }
    }

    /// Call every couple of seconds. Brings the keys back when macOS has switched them off.
    func keepAlive(accessibilityGranted: Bool) {
        let enabled = tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
        switch HotkeyTap.action(granted: accessibilityGranted, hasTap: tap != nil, enabled: enabled) {
        case .none: return
        case .start: start()
        case .stop: stop()
        case .restart:
            stop()
            start()
            FlowLog.event("hotkey.tap_restarted")
        }
        resyncModifiers()
    }

    var isRunning: Bool { tap != nil }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let mask = (1 << CGEventType.flagsChanged.rawValue)
            | (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.leftMouseDown.rawValue)
            | (1 << CGEventType.rightMouseDown.rawValue)
            | (1 << CGEventType.otherMouseDown.rawValue)
            | (1 << CGEventType.otherMouseUp.rawValue)
        let context = Unmanaged.passUnretained(self).toOpaque()

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userInfo).takeUnretainedValue()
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
            CFMachPortInvalidate(tap)
        }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), runLoopSource, .commonModes)
        }
        runLoopSource = nil
        tap = nil
        notASingleTap()
    }

    private func isFlagHeld(_ binding: TriggerBinding, in rawFlags: UInt64) -> Bool {
        switch binding {
        case .fnGlobe: return rawFlags & DeviceFlag.fnGlobe != 0
        case .rightCommand: return rawFlags & DeviceFlag.rightCommand != 0
        case .rightOption: return rawFlags & DeviceFlag.rightOption != 0
        case .rightControl: return rawFlags & DeviceFlag.rightControl != 0
        case .rightShift: return rawFlags & DeviceFlag.rightShift != 0
        case .mouseButton: return false
        }
    }

    private func resyncModifiers() {
        let flags = CGEventSource.flagsState(.combinedSessionState).rawValue
        let now = ProcessInfo.processInfo.systemUptime
        if case .mouseButton = bindings.dictate {} else {
            let held = isFlagHeld(bindings.dictate, in: flags)
            if dictateKeyDown && !held {
                dictateKeyDown = false
                FlowLog.event("hotkey.resync_dictate_up")
                onAction?(.dictateUp, now)
            }
        }
        if case .mouseButton = bindings.commandAndPaste {} else {
            let held = isFlagHeld(bindings.commandAndPaste, in: flags)
            if commandKeyDown && !held {
                commandKeyDown = false
                FlowLog.event("hotkey.resync_command_up")
                onAction?(.commandUp, now)
            }
        }
    }

    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            FlowLog.event("hotkey.tap_reenabled")
            // Whatever happened meanwhile was not seen.
            notASingleTap()
            resyncModifiers()
            return
        }

        if isPaused { lastTypingTime = nil; return }

        let now = HotkeyTap.eventTime(
            raw: event.timestamp, ticksToNanoseconds: Self.ticksToNanoseconds,
            now: ProcessInfo.processInfo.systemUptime
        )

        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown || type == .keyDown { notASingleTap() }

        if type == .leftMouseDown || type == .otherMouseDown {
            lastTypingTime = nil
            onPointerDown?()
        }

        if type == .otherMouseDown || type == .otherMouseUp {
            let btn = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            let down = (type == .otherMouseDown)
            if case .mouseButton(let targetBtn) = bindings.dictate, btn == targetBtn {
                guard down != dictateKeyDown else { return }
                dictateKeyDown = down
                onAction?(down ? .dictateDown : .dictateUp, now)
            } else if case .mouseButton(let targetBtn) = bindings.commandAndPaste, btn == targetBtn {
                handleCommandBinding(down: down, alone: false, at: now)
            }
            return
        }

        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))

        switch type {
        case .keyDown where PersonalFlowInputEvent.isSynthetic(event):
            return

        case .keyDown where keyCode == bindings.cancelKeyCode:
            lastTypingTime = nil
            onTypingBoundary?(false)
            gestures.interrupt()
            onAction?(.cancel, now)

        case .keyDown:
            let modifiers = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn])
            let boundaryCodes: Set<UInt16> = [49, 43, 47, 41, 44, 18]
            let boundary = boundaryCodes.contains(keyCode) && (keyCode != 18 || event.flags.contains(.maskShift))
            let recentTyping = lastTypingTime.map { now - $0 < 2 } ?? false
            let ordinary = modifiers.isEmpty && !dictateKeyDown && !commandKeyDown
            onTypingBoundary?(ordinary && boundary && recentTyping)
            // Retain timing only, and discard it for shortcuts, navigation and boundaries.
            let letterOrDigit = (keyCode <= 35 && ![10, 24, 27, 30, 33].contains(keyCode))
                || [37, 38, 40, 45, 46].contains(keyCode)
            lastTypingTime = ordinary && !boundary && letterOrDigit ? now : nil
            gestures.interrupt()
            if dictateKeyDown { onAction?(.dictateChord, now) }
            if commandKeyDown { onAction?(.commandChord, now) }

        case .flagsChanged where bindings.dictate.matchesKeyCode(keyCode) || (bindings.dictate == .fnGlobe && keyCode == 0):
            notASingleTap()
            let down = isFlagHeld(bindings.dictate, in: event.flags.rawValue)
            guard down != dictateKeyDown else { return }
            dictateKeyDown = down
            onAction?(down ? .dictateDown : .dictateUp, now)

        case .flagsChanged where bindings.commandAndPaste.matchesKeyCode(keyCode):
            let down = isFlagHeld(bindings.commandAndPaste, in: event.flags.rawValue)
            handleCommandBinding(down: down, alone: isAlone(event.flags), at: now)

        case .flagsChanged:
            notASingleTap()

        default:
            break
        }
    }

    private func handleCommandBinding(down: Bool, alone: Bool, at now: Timestamp) {
        guard down != commandKeyDown else { return }
        commandKeyDown = down
        singleTapWait?.cancel()
        singleTapWait = nil
        guard !down else { return report(gestures.press(at: now, alone: alone), at: now) }
        let (events, askAt) = gestures.release(at: now, alone: alone)
        report(events, at: now)
        if let askAt { waitForSingleTap(releasedAt: now, askAt: askAt) }
    }

    private func report(_ events: [CommandKeyGestures.Event], at now: Timestamp) {
        for event in events {
            switch event {
            case .down: onAction?(.commandDown, now)
            case .up: onAction?(.commandUp, now)
            case .doubleTap: onAction?(.pasteLast, now)
            }
        }
    }
}

extension HotkeyManager {
    private func notASingleTap() {
        gestures.interruptSingle()
        singleTapWait?.cancel()
        singleTapWait = nil
    }

    /// The hold and the double tap were already reported. Nothing but the list waits for this.
    private func waitForSingleTap(releasedAt: Timestamp, askAt: Timestamp) {
        singleTapWait = Task { @MainActor [weak self] in
            // A second tap may already be waiting in the event queue. Give it time to arrive.
            try? await Task.sleep(for: .seconds(max(0, askAt + 0.06 - ProcessInfo.processInfo.systemUptime)))
            guard !Task.isCancelled, let self else { return }
            let fired = ProcessInfo.processInfo.systemUptime
            // Keys are not reported while a password is typed, and scrolling never is.
            let scrolled = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .scrollWheel)
            guard gestures.tapped(at: max(fired, askAt)), !IsSecureEventInputEnabled(),
                  scrolled > fired - releasedAt + 0.25 else { return }
            onAction?(.commandTapped, fired)
        }
    }

    /// No other modifier, no mouse button and no password being typed.
    private func isAlone(_ flags: CGEventFlags) -> Bool {
        // The low bits name each modifier key on its own side: Control, Shift, Command, Option, right Control.
        let own: UInt64 = switch bindings.commandAndPaste {
        case .rightCommand: DeviceFlag.rightCommand
        case .rightOption: DeviceFlag.rightOption
        case .rightControl: DeviceFlag.rightControl
        case .rightShift: DeviceFlag.rightShift
        case .fnGlobe, .mouseButton: 0
        }
        let others = flags.rawValue & (0x207F | DeviceFlag.fnGlobe) & ~own
        return own != 0 && others == 0 && !dictateKeyDown && NSEvent.pressedMouseButtons == 0 && !IsSecureEventInputEnabled()
    }
}

enum PersonalFlowInputEvent {
    private static let marker: Int64 = 0x50464C4F57

    private static func post(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.post(tap: .cghidEventTap)
    }

    /// ⌘ plus a key, sent to whatever is frontmost. Needs Accessibility.
    @discardableResult
    static func postCommand(_ key: CGKeyCode) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        post(down)
        post(up)
        return true
    }

    static func isSynthetic(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }
}
