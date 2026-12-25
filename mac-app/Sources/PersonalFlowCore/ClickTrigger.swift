import Foundation

/// A key together with the modifiers held for it, the way a mapped mouse button or key sends it.
public struct KeyChord: Codable, Sendable, Hashable {
    public struct Modifiers: OptionSet, Codable, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    public let keyCode: UInt16
    public let modifiers: Modifiers
    /// What the keyboard in use prints on the key. For showing only.
    public let label: String

    public init(keyCode: UInt16, modifiers: Modifiers = [], label: String = "") {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }

    public static func == (a: KeyChord, b: KeyChord) -> Bool { a.keyCode == b.keyCode && a.modifiers == b.modifiers }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(keyCode)
        hasher.combine(modifiers)
    }

    public var displayName: String {
        let signs = [(Modifiers.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return signs.filter { modifiers.contains($0.0) }.map(\.1).joined() + (Self.names[keyCode] ?? label)
    }

    /// F1 to F20 in order.
    static let functionKeys: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]

    static let names: [UInt16: String] = {
        var names: [UInt16: String] = [36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 53: "Esc", 76: "Enter", 114: "Help",
                                       115: "Home", 116: "Page Up", 117: "Forward Delete", 119: "End", 121: "Page Down",
                                       123: "←", 124: "→", 125: "↓", 126: "↑"]
        for (index, code) in functionKeys.enumerated() { names[code] = "F\(index + 1)" }
        return names
    }()
}

/// What starts a dictation with one click and stops it with the next.
public enum ClickTrigger: Codable, Sendable, Hashable {
    /// The number macOS gives the button: 2 is the middle one.
    case mouse(Int)
    case keys(KeyChord)

    public static let middleButton = ClickTrigger.mouse(2)

    public var displayName: String {
        switch self {
        case .mouse(2): "Middle button"
        // People count buttons from one.
        case .mouse(let button): "Mouse button \(button + 1)"
        case .keys(let chord): chord.displayName
        }
    }
}

public enum TriggerRules {
    /// Shortcuts of macOS and of nearly every app that are not in the list macOS keeps itself.
    private static let taken: Set<KeyChord> = [
        KeyChord(keyCode: 53, modifiers: [.option, .command]), // Force Quit
        KeyChord(keyCode: 4, modifiers: [.option, .command]), // Hide Others
        KeyChord(keyCode: 46, modifiers: [.option, .command]), // Minimize All
        KeyChord(keyCode: 13, modifiers: [.option, .command]), // Close All
        KeyChord(keyCode: 9, modifiers: [.option, .command]), // Move here, in Finder
        KeyChord(keyCode: 12, modifiers: [.control, .command]), // Lock Screen
        KeyChord(keyCode: 3, modifiers: [.control, .command]), // Full Screen
        KeyChord(keyCode: 49, modifiers: [.control, .command]) // Emoji & Symbols
    ]

    /// Why a trigger cannot be used, or nil when it can. `system` is what macOS says it uses now, `app` what this app uses.
    public static func refusal(for trigger: ClickTrigger, system: Set<KeyChord> = [], app: Set<KeyChord> = []) -> String? {
        switch trigger {
        case .mouse(let button):
            return button >= 2 ? nil : "The left and right buttons are needed for clicking."
        case .keys(let chord):
            if app.contains(chord) { return "Personal Flow already uses \(chord.displayName)." }
            if system.contains(chord) || taken.contains(chord) { return "macOS already uses \(chord.displayName)." }
            if chord.keyCode == KeyCodes.escape { return "Esc cancels a dictation." }
            if let index = KeyChord.functionKeys.firstIndex(of: chord.keyCode) {
                return index >= 12 || !chord.modifiers.subtracting(.shift).isEmpty
                    ? nil : "Apps use \(chord.displayName). Add Control, Option or Command, or use F13 to F19."
            }
            // With fewer, the shortcut would take away typing, or a command such as Copy.
            let strong = chord.modifiers.subtracting(.shift)
            return strong.rawValue.nonzeroBitCount >= 2
                ? nil : "Apps use \(chord.displayName). Hold at least two of Control, Option and Command."
        }
    }
}

/// Decides which mouse events the app keeps from the program under the pointer.
///
/// A press is kept whole or not at all: when its down was kept, so are its drags and its up, even if the
/// setting changes in between. When its down went through, so does the rest.
public struct MouseButtonGate: Sendable {
    public enum Phase: Sendable { case down, drag, up }
    public enum Verdict: Equatable, Sendable {
        case pass
        case keep
        /// Kept, and a press or release of the trigger.
        case trigger(down: Bool)
    }

    /// The buttons that start something now. Empty while the app is paused.
    public var buttons: Set<Int> = []
    private var kept: Set<Int> = []

    public init() {}

    /// Option makes it an ordinary click.
    public mutating func handle(_ phase: Phase, button: Int, optionHeld: Bool) -> Verdict {
        switch phase {
        case .down:
            guard buttons.contains(button), !optionHeld else {
                kept.remove(button)
                return .pass
            }
            kept.insert(button)
            return .trigger(down: true)
        case .drag:
            return kept.contains(button) ? .keep : .pass
        case .up:
            return kept.remove(button) == nil ? .pass : .trigger(down: false)
        }
    }

    /// macOS switched the tap off for a while. Returns the buttons whose release was missed.
    public mutating func tapWasOff(isStillDown: (Int) -> Bool) -> [Int] {
        let released = kept.filter { !isStillDown($0) }.sorted()
        kept.subtract(released)
        return released
    }
}

/// The words of the test line in Settings. It is only told about the assigned triggers.
public struct PressReport: Sendable {
    private let timing: DictationTiming
    private var name = ""
    private var downAt: Timestamp?
    private var lastClick: (name: String, at: Timestamp)?

    public init(timing: DictationTiming = .default) { self.timing = timing }

    public mutating func down(_ name: String, at now: Timestamp) -> String {
        self.name = name
        downAt = now
        return "\(name), pressed"
    }

    /// Nil when the press began before the test did.
    public mutating func up(_ name: String, at now: Timestamp) -> String? {
        guard let start = downAt, self.name == name else { return nil }
        downAt = nil
        let held = max(0, now - start)
        guard held < timing.clickHoldThreshold else {
            lastClick = nil
            return "\(name), held \(held.formatted(.number.precision(.fractionLength(1)).locale(Locale(identifier: "en_US")))) s"
        }
        if let last = lastClick, last.name == name, start - last.at <= timing.doubleClickWindow {
            lastClick = nil
            return "\(name), double click"
        }
        lastClick = (name, start)
        return "\(name), click"
    }
}
