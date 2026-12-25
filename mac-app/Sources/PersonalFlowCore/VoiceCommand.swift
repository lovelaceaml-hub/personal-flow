import Foundation

/// Everything that can be done to the Mac by voice. Nothing outside this list exists: no shell, no scripts.
public enum VoiceCommand: Equatable, Sendable {
    public enum Scroll: Sendable { case up, down, top, bottom }
    public enum Window: Sendable { case minimize, fullScreen, leaveFullScreen, leftHalf, rightHalf, fill }
    public enum Sound: Sendable { case louder, quieter, mute, unmute, playPause, next, previous }

    case open(app: String)
    case click(name: String)
    case scroll(Scroll)
    case back, forward
    case newTab, nextTab, previousTab, closeTab
    case window(Window)
    case closeWindow, quit
    case press(KeyChord)
    case sound(Sound)
    case selectAll, copy, paste, undo, redo
    case type(String)
}

/// Turns a spoken sentence into one command, with rules on this Mac. A sentence has to match as a whole: "I will open
/// the window later" is no command, and neither is anything close to one.
public enum VoiceCommandRules {
    private static let whole: [String: VoiceCommand] = [
        "scroll up": .scroll(.up), "page up": .scroll(.up),
        "scroll down": .scroll(.down), "page down": .scroll(.down),
        "scroll to top": .scroll(.top), "scroll to the top": .scroll(.top), "go to the top": .scroll(.top),
        "scroll to bottom": .scroll(.bottom), "scroll to the bottom": .scroll(.bottom), "go to the bottom": .scroll(.bottom),
        "go back": .back, "back": .back, "go forward": .forward, "forward": .forward,
        "new tab": .newTab, "open new tab": .newTab, "open a new tab": .newTab,
        "next tab": .nextTab, "previous tab": .previousTab, "close tab": .closeTab, "close this tab": .closeTab, "close the tab": .closeTab,
        "minimize": .window(.minimize), "minimize window": .window(.minimize), "minimize the window": .window(.minimize),
        "full screen": .window(.fullScreen), "enter full screen": .window(.fullScreen), "exit full screen": .window(.leaveFullScreen), "leave full screen": .window(.leaveFullScreen),
        "left half": .window(.leftHalf), "window left": .window(.leftHalf), "move window left": .window(.leftHalf),
        "right half": .window(.rightHalf), "window right": .window(.rightHalf), "move window right": .window(.rightHalf),
        "fill the screen": .window(.fill), "maximize": .window(.fill), "maximize window": .window(.fill),
        "close window": .closeWindow, "close this window": .closeWindow, "close the window": .closeWindow,
        "quit": .quit, "quit app": .quit, "quit this app": .quit,
        "louder": .sound(.louder), "volume up": .sound(.louder), "turn it up": .sound(.louder),
        "quieter": .sound(.quieter), "volume down": .sound(.quieter), "turn it down": .sound(.quieter),
        "mute": .sound(.mute), "unmute": .sound(.unmute),
        "play": .sound(.playPause), "pause": .sound(.playPause), "play music": .sound(.playPause), "pause music": .sound(.playPause),
        "next song": .sound(.next), "next track": .sound(.next), "previous song": .sound(.previous), "previous track": .sound(.previous),
        "select all": .selectAll, "select everything": .selectAll,
        "copy": .copy, "copy that": .copy, "copy this": .copy, "paste": .paste, "paste that": .paste,
        "undo": .undo, "undo that": .undo, "redo": .redo, "redo that": .redo
    ]

    private static let keys: [String: UInt16] = {
        var keys: [String: UInt16] = [
            "return": 36, "enter": 36, "tab": 48, "space": 49, "space bar": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
            "left arrow": 123, "right arrow": 124, "down arrow": 125, "up arrow": 126, "arrow left": 123, "arrow right": 124,
            "arrow down": 125, "arrow up": 126, "left": 123, "right": 124, "down": 125, "up": 126,
            "home": 115, "end": 119, "page up": 116, "page down": 121
        ]
        // Where the letters sit on the keyboard, not what a layout prints there.
        let letters: [(String, UInt16)] = [
            ("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7), ("c", 8), ("v", 9), ("b", 11), ("q", 12),
            ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17), ("1", 18), ("2", 19), ("3", 20), ("4", 21), ("6", 22), ("5", 23),
            ("9", 25), ("7", 26), ("8", 28), ("0", 29), ("o", 31), ("u", 32), ("i", 34), ("p", 35), ("l", 37), ("j", 38), ("k", 40),
            ("n", 45), ("m", 46)
        ]
        for (letter, code) in letters { keys[letter] = code }
        for (index, code) in KeyChord.functionKeys.enumerated() { keys["f\(index + 1)"] = code }
        return keys
    }()

    /// The letter or number this app expects on a key. Nil for keys that are the same on every keyboard.
    public static func letter(onKey code: UInt16) -> String? {
        switch code {
        case 30: "]"
        case 33: "["
        default: keys.first { $0.value == code && $0.key.count == 1 }?.key
        }
    }

    private static let modifiers: [String: KeyChord.Modifiers] = [
        "command": .command, "cmd": .command, "control": .control, "ctrl": .control,
        "option": .option, "alt": .option, "shift": .shift
    ]

    public static func command(from spoken: String) -> VoiceCommand? {
        let sentence = trimmed(spoken)
        // What is typed keeps its capitals and marks. Only the word before it is a command.
        if let text = rest(of: spoken.trimmingCharacters(in: .whitespacesAndNewlines), after: ["type"]) {
            let line = text.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            return line.isEmpty ? nil : .type(line)
        }
        let plain = sentence.lowercased()
        if let command = whole[plain] { return command }
        if let name = rest(of: sentence, after: ["click on", "click the", "click", "press the button", "choose"]) { return .click(name: name) }
        if let app = rest(of: sentence, after: ["open the app", "open", "switch to", "go to", "show me"]) { return .open(app: app) }
        if let named = rest(of: plain, after: ["press the", "press", "hit"]) { return chord(named).map(VoiceCommand.press) }
        return nil
    }

    static func chord(_ spoken: String) -> KeyChord? {
        var name = spoken.replacingOccurrences(of: "+", with: " ").replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").joined(separator: " ")
        if name.hasSuffix(" key") { name.removeLast(4) }
        var held: KeyChord.Modifiers = []
        while let space = name.firstIndex(of: " "), let modifier = modifiers[String(name[..<space])] {
            held.insert(modifier)
            name = String(name[name.index(after: space)...])
        }
        guard let code = keys[name] else { return nil }
        // A single letter is typing, not a key to press.
        if held.isEmpty, name.count == 1 { return nil }
        return KeyChord(keyCode: code, modifiers: held, label: name.uppercased())
    }

    private static func trimmed(_ spoken: String) -> String {
        var sentence = spoken.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        for polite in ["please ", "can you ", "could you "] where sentence.lowercased().hasPrefix(polite) {
            sentence.removeFirst(polite.count)
        }
        if sentence.lowercased().hasSuffix(" please") { sentence.removeLast(7) }
        return sentence.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private static func rest(of sentence: String, after starts: [String]) -> String? {
        for start in starts where sentence.lowercased().hasPrefix(start + " ") {
            let name = sentence.dropFirst(start.count + 1).trimmingCharacters(in: .whitespaces)
            return name.isEmpty ? nil : name
        }
        return nil
    }
}

/// What has to happen before a command runs.
public enum VoiceCommandRisk: Equatable, Sendable {
    case runsAtOnce
    /// Shown, and done only after a click or Return.
    case asks
}

public enum VoiceCommandPolicy {
    /// Buttons that only look around. Every other name asks first, so an unknown one can never send, delete or buy.
    /// "Reply" is not here: in a comment box it is the button that posts.
    private static let harmless: Set<String> = [
        "search", "find", "home", "inbox", "today", "show more", "show less", "more", "zoom in", "zoom out",
        "sidebar", "show sidebar", "hide sidebar"
    ]

    /// Letters and a paste can start something there without Return.
    private static let terminals: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
        "org.alacritty", "io.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "com.microsoft.vscode",
        "com.todesktop.230313mzl4w4u92", "dev.zed.zed"
    ]

    /// ⌘[ and ⌘] go back and forward here. In editors, Notes and Mail the same keys move the text in and out.
    private static let navigates: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome", "com.google.chrome.beta", "com.google.chrome.canary",
        "org.chromium.chromium", "com.microsoft.edgemac", "com.brave.browser", "company.thebrowser.browser", "company.thebrowser.dia",
        "com.vivaldi.vivaldi", "com.operasoftware.opera", "com.kagi.kagimacos", "com.duckduckgo.macos.browser",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "com.apple.finder", "com.apple.appstore"
    ]

    private static let harmlessKeys: Set<KeyChord> = {
        let alone: [UInt16] = [53, 48, 115, 119, 116, 121, 123, 124, 125, 126]
        // Select all, copy, find, new tab, undo.
        let withCommand: [UInt16] = [0, 8, 3, 17, 6]
        return Set(alone.map { KeyChord(keyCode: $0) } + withCommand.map { KeyChord(keyCode: $0, modifiers: .command) })
    }()

    public static func risk(of command: VoiceCommand, inFront bundleID: String? = nil) -> VoiceCommandRisk {
        switch command {
        case .open, .scroll, .back, .forward, .newTab, .nextTab, .previousTab, .window, .sound, .selectAll, .copy, .undo:
            .runsAtOnce
        case .paste, .type: terminals.contains(bundleID?.lowercased() ?? "") ? .asks : .runsAtOnce
        // Redo can repeat a deletion that was just taken back.
        case .closeTab, .closeWindow, .quit, .redo: .asks
        case .press(let chord): harmlessKeys.contains(chord) ? .runsAtOnce : .asks
        case .click(let name): harmless.contains(comparable(name)) ? .runsAtOnce : .asks
        }
    }

    /// Two names are the same when only capitals, accents, marks and spaces differ. Nothing looser: a near match could be
    /// the wrong button.
    public static func comparable(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Windows that give permissions.
    private static let permissionApps: Set<String> = [
        "com.apple.systempreferences", "com.apple.securityagent", "com.apple.coreservices.uiagent",
        "com.apple.usernotificationcenter", "com.apple.localauthentication.uiagent"
    ]

    /// Nil when the command may act there. `bundleID` is the app in front, and nil when nobody knows.
    public static func refusal(of command: VoiceCommand, inFront bundleID: String?, secureInput: Bool) -> String? {
        switch command {
        // These do not act on what is in front.
        case .open, .sound: return nil
        default: break
        }
        if secureInput { return "Not while a password is being typed." }
        guard let bundleID else { return "No app is in front." }
        if permissionApps.contains(bundleID.lowercased()) || PasswordApps.contains(bundleID) {
            return "Not in this window. It holds passwords or permissions."
        }
        if command == .back || command == .forward, !navigates.contains(bundleID.lowercased()) {
            return "Back and forward work in browsers, Finder and the App Store."
        }
        return nil
    }
}

/// Password managers. Nothing in them is read, clicked or typed.
public enum PasswordApps {
    private static let makers = [
        "com.1password.", "com.agilebits.", "com.apple.keychainaccess", "com.apple.passwords", "com.bitwarden.", "com.lastpass.",
        "com.dashlane.", "org.keepassxc.", "in.sinew.enpass", "me.proton.pass", "com.markmcguill.strongbox", "com.nordsec.nordpass"
    ]

    public static func contains(_ bundleID: String?) -> Bool {
        guard let bundleID = bundleID?.lowercased() else { return false }
        return makers.contains { bundleID.hasPrefix($0) }
    }
}
