import AppKit
import PersonalFlowCore
import Synchronization

/// Keeps the assigned mouse buttons from the program under the pointer.
///
/// It is the only tap in the app that can hold an event back, so it asks for the extra mouse buttons and nothing
/// else: typing, the left and right buttons and scrolling never pass through it. It runs on a thread of its own,
/// because macOS lets every click wait for the answer, and the main thread can be busy.
final class MouseButtonTap: @unchecked Sendable {
    struct Press: Sendable {
        enum Kind: Sendable { case down, up, releaseMissed }
        let button: Int
        let kind: Kind
        let time: Timestamp
    }

    private let gate = Mutex(MouseButtonGate())
    private let onPress: @Sendable (Press) -> Void
    /// Written on the main thread before the tap's thread starts, or on that thread. Guarded by `lock`.
    private let lock = NSLock()
    private var port: CFMachPort?
    private var loop: CFRunLoop?

    /// `onPress` runs on the tap's thread and must return at once.
    init(onPress: @escaping @Sendable (Press) -> Void) { self.onPress = onPress }

    var isRunning: Bool { lock.withLock { port != nil } }
    var isEnabled: Bool { lock.withLock { port.map { CGEvent.tapIsEnabled(tap: $0) } ?? false } }

    /// A press that is already down stays with the app until it is released.
    func setButtons(_ buttons: Set<Int>) { gate.withLock { $0.buttons = buttons } }

    @discardableResult
    func start() -> Bool {
        guard !isRunning else { return true }
        let types: [CGEventType] = [.otherMouseDown, .otherMouseDragged, .otherMouseUp]
        // The tap holds on to this object until its thread ends.
        let context = Unmanaged.passRetained(self)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: types.reduce(0) { $0 | CGEventMask(1) << CGEventMask($1.rawValue) },
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<MouseButtonTap>.fromOpaque(context).takeUnretainedValue()
                return tap.keeps(type, event) ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: context.toOpaque()
        ) else {
            context.release()
            FlowLog.failure("hotkey.mouse_tap_create_failed", code: .accessibilityDenied)
            return false
        }
        lock.withLock { self.port = port }
        let thread = Thread { [self] in
            defer { Unmanaged<MouseButtonTap>.fromOpaque(context.toOpaque()).release() }
            guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            let current = lock.withLock { () -> Bool in
                guard self.port === port else { return false }
                loop = CFRunLoopGetCurrent()
                return true
            }
            if current { CFRunLoopRun() }
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        thread.name = "Mouse button"
        thread.qualityOfService = .userInteractive
        thread.start()
        return true
    }

    func stop() {
        let (ending, endingLoop) = lock.withLock {
            defer { port = nil; loop = nil }
            return (port, loop)
        }
        if let ending {
            CGEvent.tapEnable(tap: ending, enable: false)
            // Without its port the loop ends by itself, also when it has not begun yet and would miss the stop.
            CFMachPortInvalidate(ending)
        }
        if let endingLoop { CFRunLoopStop(endingLoop) }
        reportMissedReleases()
    }

    /// Runs on the tap's thread. True when the event goes no further.
    private func keeps(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let phase: MouseButtonGate.Phase
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            lock.withLock { if let port { CGEvent.tapEnable(tap: port, enable: true) } }
            FlowLog.event("hotkey.mouse_tap_reenabled")
            reportMissedReleases()
            return false
        case .otherMouseDown: phase = .down
        case .otherMouseDragged: phase = .drag
        case .otherMouseUp: phase = .up
        default: return false
        }
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        let option = event.flags.contains(.maskAlternate)
        switch gate.withLock({ $0.handle(phase, button: button, optionHeld: option) }) {
        case .pass: return false
        case .keep: return true
        case .trigger(let down):
            onPress(Press(button: button, kind: down ? .down : .up, time: HotkeyTap.eventTime(event)))
            return true
        }
    }

    private func reportMissedReleases() {
        let released = gate.withLock {
            $0.tapWasOff { button in
                CGMouseButton(rawValue: UInt32(button)).map { CGEventSource.buttonState(.hidSystemState, button: $0) } ?? false
            }
        }
        for button in released {
            onPress(Press(button: button, kind: .releaseMissed, time: ProcessInfo.processInfo.systemUptime))
        }
    }
}

extension HotkeyTap {
    private static let ticksToNanoseconds: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(max(1, info.denom))
    }()

    static func eventTime(_ event: CGEvent) -> Timestamp {
        eventTime(raw: event.timestamp, ticksToNanoseconds: ticksToNanoseconds, now: ProcessInfo.processInfo.systemUptime)
    }
}
