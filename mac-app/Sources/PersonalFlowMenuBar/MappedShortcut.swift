import AppKit
import Carbon.HIToolbox
import PersonalFlowCore

/// One shortcut that macOS hands to this app alone, with its press and its release. Unlike an event tap it never
/// sees any other key, and the shortcut does not reach the app in front.
@MainActor
final class MappedShortcut {
    var onPress: ((_ down: Bool, Timestamp) -> Void)?

    private static let signature: OSType = 0x50464D50
    /// Tells the shortcuts of this app apart. Each has its own handler, and all of them are asked.
    private let id: UInt32
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private(set) var chord: KeyChord?

    init(id: UInt32 = 1) { self.id = id }

    /// Returns false when macOS refuses, for example because another app holds the shortcut.
    @discardableResult
    func register(_ wanted: KeyChord?) -> Bool {
        if wanted == chord { return true }
        unregister()
        guard let wanted else { return true }
        guard installHandler() else { return false }
        var reference: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(wanted.keyCode), Self.carbon(wanted.modifiers),
                                         EventHotKeyID(signature: Self.signature, id: id), GetApplicationEventTarget(),
                                         OptionBits(kEventHotKeyExclusive), &reference)
        guard status == noErr, let reference else { return false }
        hotKey = reference
        chord = wanted
        return true
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        chord = nil
    }

    func stop() {
        unregister()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    private func installHandler() -> Bool {
        guard handler == nil else { return true }
        let types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        return InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let read = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                         nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard read == noErr, id.signature == MappedShortcut.signature else { return OSStatus(eventNotHandledErr) }
            let mine = MainActor.assumeIsolated { Unmanaged<MappedShortcut>.fromOpaque(context).takeUnretainedValue().id }
            guard id.id == mine else { return OSStatus(eventNotHandledErr) }
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            // Seconds since the Mac started, so a busy main thread cannot turn a pulse into a hold.
            let happened = GetEventTime(event), now = ProcessInfo.processInfo.systemUptime
            let time = happened <= now && now - happened < 10 ? happened : now
            MainActor.assumeIsolated {
                Unmanaged<MappedShortcut>.fromOpaque(context).takeUnretainedValue().onPress?(down, time)
            }
            return noErr
        }, types.count, types, Unmanaged.passUnretained(self).toOpaque(), &handler) == noErr
    }

    private nonisolated static func carbon(_ modifiers: KeyChord.Modifiers) -> UInt32 {
        var flags = 0
        if modifiers.contains(.control) { flags |= controlKey }
        if modifiers.contains(.option) { flags |= optionKey }
        if modifiers.contains(.shift) { flags |= shiftKey }
        if modifiers.contains(.command) { flags |= cmdKey }
        return UInt32(flags)
    }

    /// The shortcuts macOS uses right now, with the changes made in System Settings.
    static func usedByMacOS() -> Set<KeyChord> {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let entries = list?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return Set(entries.compactMap { entry in
            guard entry[kHISymbolicHotKeyEnabled as String] as? Bool == true,
                  let code = entry[kHISymbolicHotKeyCode as String] as? Int, (0..<0xFFFF).contains(code),
                  let flags = entry[kHISymbolicHotKeyModifiers as String] as? Int else { return nil }
            var modifiers: KeyChord.Modifiers = []
            if flags & controlKey != 0 { modifiers.insert(.control) }
            if flags & optionKey != 0 { modifiers.insert(.option) }
            if flags & shiftKey != 0 { modifiers.insert(.shift) }
            if flags & cmdKey != 0 { modifiers.insert(.command) }
            return KeyChord(keyCode: UInt16(code), modifiers: modifiers)
        })
    }
}

extension KeyChord {
    init(keyCode: UInt16, flags: CGEventFlags) {
        var modifiers: Modifiers = []
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    /// The key that was pressed, for the field in Settings.
    init(event: NSEvent) {
        var modifiers: Modifiers = []
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
        self.init(keyCode: event.keyCode, modifiers: modifiers,
                  label: (event.characters(byApplyingModifiers: []) ?? "").uppercased())
    }
}
