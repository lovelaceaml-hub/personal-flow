import AppKit
import Carbon.HIToolbox
import ApplicationServices
import PersonalFlowCore

@MainActor
struct TransformFocus {
    let pid: pid_t
    let bundleID: String
    private let element: AXUIElement
    private let range: NSRange?

    static func current() -> TransformFocus? {
        guard !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              let bundle = app.bundleIdentifier, let element = AXFocus.current() else { return nil }
        return TransformFocus(pid: app.processIdentifier, bundleID: bundle, element: element, range: AXFocus.selectedRange(element))
    }

    /// False for text on a page, where a paste would go nowhere or into another box.
    var isEditable: Bool {
        func canSet(_ name: String) -> Bool? {
            var answer: DarwinBoolean = false
            return AXUIElementIsAttributeSettable(element, name as CFString, &answer) == .success ? answer.boolValue : nil
        }
        return TransformCommandPolicy.isEditable(textCanBeSet: canSet(kAXSelectedTextAttribute), valueCanBeSet: canSet(kAXValueAttribute))
    }

    /// Where the selected text stands on the screen, from the bottom left as windows count. Nil when the app does not say.
    func selectionFrame() -> CGRect? {
        guard let range = AXFocus.attribute(element, kAXSelectedTextRangeAttribute) else { return nil }
        var value: CFTypeRef?
        var box = CGRect.zero
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString, range, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(unsafeDowncast(value as AnyObject, to: AXValue.self), .cgRect, &box),
              box.height > 0, let first = NSScreen.screens.first else { return nil }
        let frame = CGRect(x: box.minX, y: first.frame.maxY - box.maxY, width: box.width, height: box.height)
        return NSScreen.screens.contains { $0.frame.intersects(frame) } ? frame : nil
    }

    func matchesCurrent() -> Bool {
        guard let current = Self.current() else { return false }
        return pid == current.pid && bundleID == current.bundleID && CFEqual(element, current.element)
            && TransformCommandPolicy.isSamePlace(range, current.range)
    }
}

/// Carbon reserves only this explicit chord. Registration failure leaves the menu action available.
@MainActor
final class TransformShortcut {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    var onInvoke: (() -> Void)?

    /// Register the new chord before releasing the old one. A rejected registration
    /// leaves the previous shortcut intact.
    @discardableResult
    func configure(_ preference: TransformShortcutPreference) -> Bool {
        guard let keyCode = preference.keyCode else {
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = nil
            return true
        }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                guard let event, let context else { return OSStatus(eventNotHandledErr) }
                var id = EventHotKeyID()
                let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
                guard result == noErr, id.signature == 0x50465452, id.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                MainActor.assumeIsolated {
                    Unmanaged<TransformShortcut>.fromOpaque(context).takeUnretainedValue().onInvoke?()
                }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { return false }
        }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(keyCode, UInt32(controlKey | optionKey | shiftKey),
            EventHotKeyID(signature: 0x50465452, id: 1), GetApplicationEventTarget(),
            OptionBits(kEventHotKeyExclusive), &reference)
        guard status == noErr, let reference else { return false }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = reference
        return true
    }

    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
    }
}
