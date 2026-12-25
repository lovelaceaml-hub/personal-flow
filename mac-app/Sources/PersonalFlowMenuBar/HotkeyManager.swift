import AppKit
import PersonalFlowCore

@MainActor
final class HotkeyManager {

    enum Action {
        case dictateDown
        case dictateUp
        case dictateChord
        /// The mouse button or mapped shortcut that starts with one click and stops with the next.
        case clickDown
        case clickUp
        case clickReleaseMissed
        /// The trigger that listens for one command.
        case controlDown
        case controlUp
        case cancel
        case pasteLast
        case commandDown
        case commandUp
        case commandChord
    }

    var onAction: ((Action, Timestamp) -> Void)?
    var onTypingBoundary: ((Bool) -> Void)?
    var onPointerDown: (() -> Void)?
    /// A key or a click that is not one of the triggers. Return is left out, because it may be an answer.
    var onOtherInput: ((_ isPointer: Bool) -> Void)?
    /// Set while Settings tests the triggers. The presses go there and start nothing.
    var onTest: ((String) -> Void)? {
        didSet {
            report = PressReport()
            // The release of a key that is down now would go to the test and leave a recording running.
            if onTest != nil { releaseHeldKeys() }
        }
    }
    /// The chosen shortcuts that could not be had from macOS.
    var onShortcutTrouble: ((Set<ClickPurpose>) -> Void)?

    private var bindings: HotkeyBindings
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var lastTypingTime: TimeInterval?
    private var dictateKeyDown = false
    private var held: Set<ClickPurpose> = []
    private var report = PressReport()
    private let shortcuts: [ClickPurpose: MappedShortcut] = [.dictate: MappedShortcut(id: 1), .control: MappedShortcut(id: 3)]
    private var shortcutTrouble: Set<ClickPurpose> = []
    private lazy var mouse = MouseButtonTap { [weak self] press in
        // In order, and without making the click wait for the main thread.
        DispatchQueue.main.async { MainActor.assumeIsolated { self?.mousePressed(press) } }
    }
    private var commandKeyDown = false
    private var pasteLastDetector: DoubleTapDetector
    var isPaused = false {
        didSet {
            if isPaused { releaseHeldKeys() }
            followClickTriggers()
        }
    }
    /// Settings is waiting for a button or shortcut to be pressed, so the present one must reach its window.
    var isChoosing = false {
        didSet {
            if isChoosing { releaseHeldKeys() }
            followClickTriggers()
        }
    }

    private enum DeviceFlag {
        static let fnGlobe: UInt64 = CGEventFlags.maskSecondaryFn.rawValue
        static let rightCommand: UInt64 = 0x0000_0010
        static let rightOption: UInt64 = 0x0000_0040
        static let rightControl: UInt64 = 0x0000_2000
        static let rightShift: UInt64 = 0x0000_0004
    }

    init(bindings: HotkeyBindings = .default, timing: DictationTiming = .default) {
        self.bindings = bindings
        self.pasteLastDetector = DoubleTapDetector(
            holdThreshold: timing.holdThreshold, window: timing.tapWindow
        )
    }

    func updateBindings(_ newBindings: HotkeyBindings) {
        // The old key's release would no longer be recognised, leaving a recording running.
        releaseHeldKeys()
        bindings = newBindings
        followClickTriggers()
    }

    private func releaseHeldKeys() {
        let now = ProcessInfo.processInfo.systemUptime
        if dictateKeyDown {
            dictateKeyDown = false
            onAction?(.dictateUp, now)
        }
        for purpose in held { onAction?(purpose == .dictate ? .clickUp : .controlUp, now) }
        held = []
        if commandKeyDown {
            commandKeyDown = false
            onAction?(.commandUp, now)
        }
    }

    /// Call every couple of seconds. Brings the keys back when macOS has switched them off.
    func keepAlive(accessibilityGranted: Bool) {
        let enabled = tap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false
        let action = HotkeyTap.action(granted: accessibilityGranted, hasTap: tap != nil, enabled: enabled)
        switch action {
        case .none: break
        case .start: start()
        case .stop: stop()
        case .restart:
            stop()
            start()
            FlowLog.event("hotkey.tap_restarted")
        }
        if action != .none { resyncModifiers() }
        // The mouse tap dies on its own, so it is looked at even when the other one is well.
        if mouse.isRunning, !mouse.isEnabled {
            mouse.stop()
            FlowLog.event("hotkey.mouse_tap_restarted")
        }
        followClickTriggers()
    }

    /// Runs the mouse tap and holds the shortcut only while they are assigned and wanted. The mouse tap always
    /// starts after the listening one and stops with it, which puts it first in line.
    private func followClickTriggers() {
        let active = tap != nil && !isPaused && !isChoosing
        let buttons = active ? bindings.clickButtons : []
        mouse.setButtons(buttons)
        if !buttons.isEmpty { mouse.start() } else if tap == nil || bindings.clickButtons.isEmpty { mouse.stop() }
        // All are let go first, so that two of them can trade places.
        for (purpose, shortcut) in shortcuts where shortcut.chord != bindings.chord(for: purpose) { shortcut.unregister() }
        let trouble = Set(shortcuts.filter { !$1.register(active ? bindings.chord(for: $0) : nil) }.keys)
        if trouble != shortcutTrouble {
            shortcutTrouble = trouble
            if !trouble.isEmpty { FlowLog.event("hotkey.shortcut_unavailable") }
            onShortcutTrouble?(trouble)
        }
    }

    /// Whether another app holds the shortcut. Asked while Settings is choosing, when this app has let go of its own.
    func isFree(_ chord: KeyChord) -> Bool {
        let probe = MappedShortcut(id: 4)
        defer { probe.stop() }
        return probe.register(chord)
    }

    private func mousePressed(_ press: MouseButtonTap.Press) {
        // The listening tap does not see a click that was kept.
        lastTypingTime = nil
        if press.kind == .down { onPointerDown?() }
        guard let purpose = bindings.purpose(ofButton: press.button) else { return }
        clicked(press.kind, purpose, name: ClickTrigger.mouse(press.button).displayName, at: press.time)
    }

    private func clicked(_ kind: MouseButtonTap.Press.Kind, _ purpose: ClickPurpose, name: String, at time: Timestamp) {
        // A trigger pressed just before a pause arrives after it. Its release was already reported.
        if isPaused || isChoosing { return }
        if kind == .down { held.insert(purpose) } else { held.remove(purpose) }
        if reportTest(down: kind == .down, name: name, at: time) { return }
        if purpose == .control {
            onAction?(kind == .down ? .controlDown : .controlUp, time)
            return
        }
        switch kind {
        case .down: onAction?(.clickDown, time)
        case .up: onAction?(.clickUp, time)
        case .releaseMissed: onAction?(.clickReleaseMissed, time)
        }
    }

    /// True while Settings tests the triggers.
    private func reportTest(down: Bool, name: String, at time: Timestamp) -> Bool {
        guard let onTest else { return false }
        if let words = down ? report.down(name, at: time) : report.up(name, at: time) { onTest(words) }
        return true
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
        for (purpose, shortcut) in shortcuts {
            shortcut.onPress = { [weak self, weak shortcut] down, time in
                guard let self, let chord = shortcut?.chord else { return }
                self.lastTypingTime = nil
                self.clicked(down ? .down : .up, purpose, name: chord.displayName, at: time)
            }
        }
        followClickTriggers()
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
        // A shortcut that is let go of here may never report its release. The mouse tap reports its own.
        let now = ProcessInfo.processInfo.systemUptime
        for (purpose, shortcut) in shortcuts where held.contains(purpose) {
            if let chord = shortcut.chord { clicked(.releaseMissed, purpose, name: chord.displayName, at: now) }
        }
        followClickTriggers()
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
            resyncModifiers()
            return
        }

        if isPaused { lastTypingTime = nil; return }

        let now = HotkeyTap.eventTime(event)

        if type == .leftMouseDown || type == .rightMouseDown || type == .otherMouseDown {
            lastTypingTime = nil
            onPointerDown?()
            let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            let isTrigger = type == .otherMouseDown && bindings.purpose(ofButton: button) != nil
                && !event.flags.contains(.maskAlternate)
            if !isTrigger { onOtherInput?(true) }
            if type != .otherMouseDown { return }
        }

        if type == .otherMouseDown || type == .otherMouseUp {
            let btn = Int(event.getIntegerValueField(.mouseEventButtonNumber))
            let down = (type == .otherMouseDown)
            if case .mouseButton(let targetBtn) = bindings.commandAndPaste, btn == targetBtn {
                handleCommandBinding(down: down, at: now)
            } else if let purpose = bindings.purpose(ofButton: btn), !(down && event.flags.contains(.maskAlternate)) {
                // The mouse tap sits before this one, so a click seen here was not kept: macOS refused that tap, switched
                // it off, or gives it no events. It still dictates, and also reaches the app underneath.
                clicked(down ? .down : .up, purpose, name: ClickTrigger.mouse(btn).displayName, at: now)
            } else if down, commandKeyDown, bindings.clickButtons.contains(btn) {
                // Option for an ordinary click may be the voice edit key. Then the click is what it was held for.
                pasteLastDetector.interrupt()
                onAction?(.commandChord, now)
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
            pasteLastDetector.interrupt()
            onAction?(.cancel, now)

        case .keyDown:
            let chord = KeyChord(keyCode: keyCode, flags: event.flags)
            let isTrigger = ClickPurpose.allCases.contains { bindings.chord(for: $0) == chord }
            if !isTrigger, chord != KeyChord(keyCode: 36) { onOtherInput?(false) }
            let modifiers = event.flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskSecondaryFn])
            let boundaryCodes: Set<UInt16> = [49, 43, 47, 41, 44, 18]
            let boundary = boundaryCodes.contains(keyCode) && (keyCode != 18 || event.flags.contains(.maskShift))
            let recentTyping = lastTypingTime.map { now - $0 < 2 } ?? false
            let ordinary = modifiers.isEmpty && !dictateKeyDown && held.isEmpty && !commandKeyDown
            onTypingBoundary?(ordinary && boundary && recentTyping)
            // Retain timing only, and discard it for shortcuts, navigation and boundaries.
            let letterOrDigit = (keyCode <= 35 && ![10, 24, 27, 30, 33].contains(keyCode))
                || [37, 38, 40, 45, 46].contains(keyCode)
            lastTypingTime = ordinary && !boundary && letterOrDigit ? now : nil
            pasteLastDetector.interrupt()
            if dictateKeyDown, onTest == nil { onAction?(.dictateChord, now) }
            if commandKeyDown { onAction?(.commandChord, now) }

        case .flagsChanged where bindings.dictate.matchesKeyCode(keyCode) || (bindings.dictate == .fnGlobe && keyCode == 0):
            let down = isFlagHeld(bindings.dictate, in: event.flags.rawValue)
            guard down != dictateKeyDown else { return }
            dictateKeyDown = down
            if reportTest(down: down, name: bindings.dictate.displayName, at: now) { return }
            onAction?(down ? .dictateDown : .dictateUp, now)

        case .flagsChanged where bindings.commandAndPaste.matchesKeyCode(keyCode):
            let down = isFlagHeld(bindings.commandAndPaste, in: event.flags.rawValue)
            handleCommandBinding(down: down, at: now)

        default:
            break
        }
    }

    private func handleCommandBinding(down: Bool, at now: Timestamp) {
        guard down != commandKeyDown else { return }
        commandKeyDown = down
        if reportTest(down: down, name: bindings.commandAndPaste.displayName, at: now) { return }
        onAction?(down ? .commandDown : .commandUp, now)
        if down {
            pasteLastDetector.keyDown(at: now)
        } else if pasteLastDetector.keyUp(at: now) {
            onAction?(.pasteLast, now)
        }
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
    static func postCommand(_ key: CGKeyCode) -> Bool { post(key: key, flags: .maskCommand) }

    @discardableResult
    static func post(key: CGKeyCode, flags: CGEventFlags) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return false }
        down.flags = flags
        up.flags = flags
        post(down)
        post(up)
        return true
    }

    /// Types the words without touching the clipboard. A line never contains Return.
    static func type(_ text: String) -> Bool {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return false }
        var units: [UniChar] = []
        // An event carries about 20 units, and a character must not be split between two.
        func send() -> Bool {
            guard !units.isEmpty else { return true }
            for isDown in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: isDown) else { return false }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(event)
            }
            units = []
            return true
        }
        for character in text where !character.isNewline {
            let next = Array(String(character).utf16)
            if units.count + next.count > 20, !send() { return false }
            units += next
        }
        return send()
    }

    static func isSynthetic(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }
}
