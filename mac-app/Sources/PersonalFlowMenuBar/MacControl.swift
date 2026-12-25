import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreAudio
import PersonalFlowCore

/// Carries out the commands of `VoiceCommand`, and nothing else. It never types into, reads or clicks in a password
/// field, and every refusal comes back as a sentence for the pill.
@MainActor
final class MacControl {
    struct Failure: Error { let message: String }

    /// An app that did not open. Launching can take long, so nobody waits for it.
    var onLateFailure: ((String) -> Void)?

    /// The app a question was about. After the yes, the same one has to be in front.
    struct Place: Equatable {
        let pid: pid_t
        let bundleID: String?
        let name: String
    }

    static func place() -> Place? {
        NSWorkspace.shared.frontmostApplication.map {
            Place(pid: $0.processIdentifier, bundleID: $0.bundleIdentifier, name: $0.localizedName ?? "this app")
        }
    }

    /// The window and the button a question was about. The yes is for these and no others.
    struct Checked: @unchecked Sendable {
        let window: AXUIElement?
        let target: ControlTree.Target?
    }

    /// Looks whether the command could run, before the question is shown.
    func check(_ command: VoiceCommand, in place: Place?) async throws -> Checked {
        try refuse(command, in: place)
        guard let place else { return Checked(window: nil, target: nil) }
        let window = Self.window(of: place)
        guard case .click(let name) = command else { return Checked(window: window, target: nil) }
        return Checked(window: window, target: try await target(name, in: place))
    }

    func run(_ command: VoiceCommand, in place: Place?, checked: Checked?) async throws {
        try Task.checkCancellation()
        guard place == Self.place() else { throw Failure(message: "Another app came to the front. Nothing was done.") }
        if let checked, let place, !Self.same(checked.window, Self.window(of: place)) {
            throw Failure(message: "Another window came to the front. Nothing was done.")
        }
        try refuse(command, in: place)
        switch command {
        case .open(let app): try await open(app)
        case .click(let name):
            guard let place else { return }
            let target = if let known = checked?.target { known } else { try await target(name, in: place) }
            // Looking took a moment, and Esc or another app may have come in between.
            try Task.checkCancellation()
            guard place == Self.place(), !IsSecureEventInputEnabled(), ControlTree.isStill(target, called: name) else {
                throw Failure(message: "The window changed. Nothing was done.")
            }
            switch AXUIElementPerformAction(target.element, kAXPressAction as CFString) {
            case .success: break
            // A button that opens a menu or a window often answers too late.
            case .cannotComplete: throw Failure(message: "\(place.name) did not answer. It may have been clicked, so look before you repeat it.")
            default: throw Failure(message: "\(place.name) did not accept the click.")
            }
        case .scroll(.up): try press(kVK_PageUp)
        case .scroll(.down): try press(kVK_PageDown)
        case .scroll(.top): try press(kVK_Home)
        case .scroll(.bottom): try press(kVK_End)
        case .back: try press(kVK_ANSI_LeftBracket, .command)
        case .forward: try press(kVK_ANSI_RightBracket, .command)
        case .newTab: try press(kVK_ANSI_T, .command)
        case .nextTab: try press(kVK_Tab, .control)
        case .previousTab: try press(kVK_Tab, [.control, .shift])
        case .closeTab: try press(kVK_ANSI_W, .command)
        case .window(let change): try window(change, in: place)
        case .closeWindow: try closeWindow(in: place)
        case .quit:
            // The app asks about unsaved work itself.
            guard let place, NSRunningApplication(processIdentifier: place.pid)?.terminate() == true else {
                throw Failure(message: "The app did not quit.")
            }
        case .press(let chord): try press(Int(chord.keyCode), chord.modifiers)
        case .sound(let change): sound(change)
        case .selectAll: try press(kVK_ANSI_A, .command)
        case .copy: try press(kVK_ANSI_C, .command)
        case .paste: try press(kVK_ANSI_V, .command)
        case .undo: try press(kVK_ANSI_Z, .command)
        case .redo: try press(kVK_ANSI_Z, [.command, .shift])
        case .type(let text): try type(text)
        }
    }

    private func refuse(_ command: VoiceCommand, in place: Place?) throws {
        if let refusal = VoiceCommandPolicy.refusal(of: command, inFront: place?.bundleID, secureInput: IsSecureEventInputEnabled()) {
            throw Failure(message: refusal)
        }
        switch command {
        case .type, .paste, .press, .selectAll, .copy, .undo, .redo, .scroll, .back, .forward, .newTab, .nextTab, .previousTab,
             .closeTab:
            // A panel of another app can have the keyboard while this one is in front. The app is asked for and not the
            // field, because a field in a web page can belong to a process of its own.
            var owner: pid_t = 0
            if let holder = AXFocus.element(AXFocus.attribute(AXUIElementCreateSystemWide(), kAXFocusedApplicationAttribute)),
               AXUIElementGetPid(holder, &owner) == .success, owner != place?.pid {
                throw Failure(message: "The keyboard is in another app. Nothing was done.")
            }
            let field = AXFocus.current()
            if let field, ControlTree.isPassword(field) { throw Failure(message: "Not in a password field.") }
            // In a text on a web page the same keys move the paragraph.
            if command == .back || command == .forward, Self.isTextField(field) {
                throw Failure(message: "Click outside the text first.")
            }
            // Elsewhere the letters would be shortcuts of the app, and some of those delete.
            if case .type = command, !Self.isTextField(field) {
                throw Failure(message: "Click into a text field first.")
            }
        default: break
        }
    }

    private static func isTextField(_ element: AXUIElement?) -> Bool {
        guard let element else { return false }
        var canChange: DarwinBoolean = false
        let answer = AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &canChange)
        return answer == .success && canChange.boolValue
    }

    // MARK: - Apps

    private func open(_ spoken: String) async throws {
        let wanted = VoiceCommandPolicy.comparable(spoken)
        let running = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && VoiceCommandPolicy.comparable($0.localizedName ?? "") == wanted
        }
        if let app = running.first, let url = app.bundleURL { return launch(url, spoken) }
        let matches = await Task.detached { Self.installed(named: wanted) }.value
        guard let url = matches.first else { throw Failure(message: "No app is called “\(spoken.prefix(40))”.") }
        try Task.checkCancellation()
        launch(url, spoken)
    }

    private func launch(_ url: URL, _ spoken: String) {
        let message = "“\(spoken.prefix(40))” did not open."
        NSWorkspace.shared.openApplication(at: url, configuration: .init()) { @Sendable [weak self] _, error in
            guard error != nil else { return }
            Task { @MainActor in self?.onLateFailure?(message) }
        }
    }

    /// Apps in the usual folders whose name is exactly the one that was said. The Applications folder of the user is
    /// left out, because Shortcuts keeps automations there that run when they are opened.
    private nonisolated static func installed(named wanted: String) -> [URL] {
        let files = FileManager.default
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities"]
        return folders.flatMap { folder in
            ((try? files.contentsOfDirectory(at: URL(fileURLWithPath: folder), includingPropertiesForKeys: nil)) ?? []).filter {
                $0.pathExtension == "app" && (VoiceCommandPolicy.comparable($0.deletingPathExtension().lastPathComponent) == wanted
                    || VoiceCommandPolicy.comparable(files.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")) == wanted)
            }
        }
    }

    // MARK: - Buttons, links and menu items

    private func target(_ name: String, in place: Place) async throws -> ControlTree.Target {
        let pid = place.pid
        // Every step asks the other app, so this never runs on the main thread.
        let found = await Task.detached(priority: .userInitiated) { ControlTree.find(name, pid: pid) }.value
        switch found {
        case .one(let target): return target
        case .none: throw Failure(message: "“\(name.prefix(40))” is not in this window.")
        case .several(let count): throw Failure(message: "“\(name.prefix(40))” is there \(count) times. Click it yourself.")
        case .unreadable: throw Failure(message: "\(place.name) did not answer in time. Nothing was clicked.")
        case .tooLarge: throw Failure(message: "This window has too much in it to look through. Nothing was clicked.")
        }
    }

    // MARK: - Windows

    private static func window(of place: Place) -> AXUIElement? {
        AXFocus.element(AXFocus.attribute(AXUIElementCreateApplication(place.pid), kAXFocusedWindowAttribute))
    }

    private static func same(_ one: AXUIElement?, _ other: AXUIElement?) -> Bool {
        guard let one, let other else { return one == nil && other == nil }
        return CFEqual(one, other)
    }

    private func focusedWindow(in place: Place?) throws -> AXUIElement {
        guard let place, let window = Self.window(of: place) else { throw Failure(message: "No window is in front.") }
        return window
    }

    private func closeWindow(in place: Place?) throws {
        guard let button = AXFocus.element(AXFocus.attribute(try focusedWindow(in: place), kAXCloseButtonAttribute)) else {
            throw Failure(message: "This window cannot be closed this way.")
        }
        switch AXUIElementPerformAction(button, kAXPressAction as CFString) {
        case .success: break
        case .cannotComplete: throw Failure(message: "The app did not answer. Look whether the window closed before you repeat it.")
        default: throw Failure(message: "This window cannot be closed this way.")
        }
    }

    private func window(_ change: VoiceCommand.Window, in place: Place?) throws {
        let window = try focusedWindow(in: place)
        let done: Bool
        switch change {
        case .minimize:
            done = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) == .success
        case .fullScreen, .leaveFullScreen:
            let wanted: CFBoolean = change == .fullScreen ? kCFBooleanTrue : kCFBooleanFalse
            done = AXUIElementSetAttributeValue(window, "AXFullScreen" as CFString, wanted) == .success
        case .leftHalf, .rightHalf, .fill:
            guard let primary = NSScreen.screens.first, let screen = Self.screen(of: window, primary: primary) else {
                throw Failure(message: "The window did not move.")
            }
            var area = screen.visibleFrame
            if change != .fill { area.size.width = (area.width / 2).rounded(.down) }
            if change == .rightHalf { area.origin.x = screen.visibleFrame.maxX - area.width }
            // Accessibility counts from the top of the first screen, AppKit from its bottom.
            var origin = CGPoint(x: area.minX, y: primary.frame.maxY - area.maxY)
            var size = area.size
            guard let place = AXValueCreate(.cgPoint, &origin), let extent = AXValueCreate(.cgSize, &size) else { return }
            // Size, place, size: an app limits a size to the screen the window is on at that moment.
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent)
            let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, place)
            done = moved == .success && AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, extent) == .success
        }
        guard done else { throw Failure(message: "This window cannot be changed this way.") }
    }

    private static func screen(of window: AXUIElement, primary: NSScreen) -> NSScreen? {
        var origin = CGPoint.zero
        guard let value = AXFocus.attribute(window, kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID(),
              AXValueGetValue(value as! AXValue, .cgPoint, &origin) else { return NSScreen.main }
        let point = CGPoint(x: origin.x + 20, y: primary.frame.maxY - origin.y - 20)
        return NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }

    // MARK: - Keys

    private func press(_ key: Int, _ modifiers: KeyChord.Modifiers = []) throws {
        // Letters are looked for where a US keyboard has them. Elsewhere Command A could be Command Q.
        if let letter = VoiceCommandRules.letter(onKey: UInt16(key)), Self.printed(on: UInt16(key)) != letter {
            throw Failure(message: "This shortcut is not possible with your keyboard layout.")
        }
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        guard PersonalFlowInputEvent.post(key: CGKeyCode(key), flags: flags) else { throw Failure(message: "The key could not be sent.") }
    }

    /// What a key means together with Command. Some layouts change the letters only without it.
    private static func printed(on key: UInt16) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0
        var characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes -> OSStatus in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return -1 }
            return UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8), UInt32(LMGetKbdType()),
                                  OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters)
        }
        return status == noErr ? String(utf16CodeUnits: characters, count: length).lowercased() : nil
    }

    private func type(_ text: String) throws {
        guard PersonalFlowInputEvent.type(text) else { throw Failure(message: "The words could not be typed.") }
    }

    /// The keys above the numbers, so macOS shows its own volume picture.
    private func sound(_ change: VoiceCommand.Sound) {
        // The key only switches between the two, so it is left alone when the sound already is as asked.
        if change == .mute || change == .unmute, let muted = Self.isMuted(), muted == (change == .mute) { return }
        let key: Int = switch change {
        case .louder: 0
        case .quieter: 1
        case .mute, .unmute: 7
        case .playPause: 16
        case .next: 17
        case .previous: 18
        }
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)), timestamp: 0,
                               windowNumber: 0, context: nil, subtype: 8, data1: key << 16 | state << 8, data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
}

extension MacControl {
    fileprivate static func isMuted() -> Bool? {
        func read<Value>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope,
                         _ start: Value) -> Value? {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
            var value = start, size = UInt32(MemoryLayout<Value>.size)
            return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr ? value : nil
        }
        guard let device = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                                kAudioObjectPropertyScopeGlobal, AudioObjectID(0)) else { return nil }
        return read(device, kAudioDevicePropertyMute, kAudioObjectPropertyScopeOutput, UInt32(0)).map { $0 != 0 }
    }
}

/// Looks through the window in front, then the menus, for something that can be pressed and has exactly this name.
/// Names are compared and forgotten. They are not logged, saved or sent.
enum ControlTree {
    struct Target: @unchecked Sendable { let element: AXUIElement }
    enum Found: Sendable { case none, one(Target), several(Int), tooLarge, unreadable }

    private static let roles: Set<String> = [
        kAXButtonRole, "AXLink", kAXMenuItemRole, kAXMenuBarItemRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXPopUpButtonRole,
        kAXMenuButtonRole, kAXDisclosureTriangleRole
    ]

    static func isPassword(_ element: AXUIElement) -> Bool {
        string(element, kAXRoleAttribute) == "AXSecureTextField" || string(element, kAXSubroleAttribute) == "AXSecureTextField"
    }

    static func find(_ name: String, pid: pid_t, limit: Int = 6000, seconds: Double = 2) -> Found {
        let wanted = VoiceCommandPolicy.comparable(name)
        guard !wanted.isEmpty else { return .none }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        let deadline = ContinuousClock.now + .seconds(seconds)
        var looked = 0
        // A part that did not answer could hold a second button of the same name.
        var missed = false
        for root in [kAXFocusedWindowAttribute, kAXMenuBarAttribute] {
            let start = AXFocus.element(value(app, root, missed: &missed))
            // Without the window, a menu item of the same name would be taken for the button.
            if missed { return .unreadable }
            guard let start else { continue }
            var queue = [start], next = 0, matches: [AXUIElement] = []
            while next < queue.count {
                // Half a window looked through could hide a second button of the same name.
                guard looked < limit, ContinuousClock.now < deadline else { return .tooLarge }
                let here = queue[next]
                next += 1
                looked += 1
                if let role = value(here, kAXRoleAttribute, missed: &missed) as? String, roles.contains(role), isEnabled(here),
                   names(here, missed: &missed).contains(where: { VoiceCommandPolicy.comparable($0) == wanted }) {
                    matches.append(here)
                    continue
                }
                queue += children(here, missed: &missed)
            }
            if missed { return .unreadable }
            if matches.count == 1 { return .one(Target(element: matches[0])) }
            if matches.count > 1 { return .several(matches.count) }
        }
        return .none
    }

    /// The button a question was about, unless it is gone, switched off or renamed.
    static func isStill(_ target: Target, called name: String) -> Bool {
        var missed = false
        return isEnabled(target.element) && names(target.element, missed: &missed).contains {
            VoiceCommandPolicy.comparable($0) == VoiceCommandPolicy.comparable(name)
        }
    }

    private static func names(_ element: AXUIElement, missed: inout Bool) -> [String] {
        var names: [String] = []
        for attribute in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let name = value(element, attribute, missed: &missed) as? String, !name.isEmpty { names.append(name) }
        }
        if names.isEmpty {
            // A link often has its words in a text inside it.
            for child in children(element, missed: &missed).prefix(4) {
                if let name = string(child, kAXValueAttribute) ?? string(child, kAXTitleAttribute) { names.append(name) }
            }
        }
        return names
    }

    private static func isEnabled(_ element: AXUIElement) -> Bool {
        AXFocus.attribute(element, kAXEnabledAttribute) as? Bool ?? true
    }

    private static func children(_ element: AXUIElement, missed: inout Bool) -> [AXUIElement] {
        // Lists give only the rows on screen, when they can.
        (value(element, kAXVisibleChildrenAttribute, missed: &missed)
            ?? value(element, kAXChildrenAttribute, missed: &missed)) as? [AXUIElement] ?? []
    }

    private static func string(_ element: AXUIElement, _ name: String) -> String? { AXFocus.string(element, name) }

    private static func value(_ element: AXUIElement, _ name: String, missed: inout Bool) -> CFTypeRef? {
        var result: CFTypeRef?
        let answer = AXUIElementCopyAttributeValue(element, name as CFString, &result)
        if answer == .cannotComplete { missed = true }
        return answer == .success ? result : nil
    }
}
