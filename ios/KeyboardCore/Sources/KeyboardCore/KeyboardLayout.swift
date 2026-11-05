import Foundation

/// The English QWERTY layout, built directly on Apple's keyboard APIs.
///
/// This is the Phase 0B consequence of the KeyboardKit licence verdict
/// (`spikes/keyboardkit-license/VERDICT.md`): no third-party keyboard dependency, so the
/// layout is ours. Pure data with no UIKit import, which is what makes it testable on the
/// Mac with `swift test` — no simulator needed.
public enum KeyboardPlane: String, Sendable, CaseIterable {
    case letters, numbers, symbols
}

public enum Key: Sendable, Equatable {
    case character(String)
    case shift
    case backspace
    case plane(KeyboardPlane, label: String)
    case space
    /// The label is the field's own return key type — "go" in Safari's address bar,
    /// "search" in a search field, "send" in Messages. A key that always says "return"
    /// in a field that means "send" is a keyboard lying about what it does.
    case `return`(String)
    case globe

    /// Width relative to a single letter key. Used by the view to lay a row out.
    public var relativeWidth: Double {
        switch self {
        case .character: return 1
        case .shift, .backspace: return 1.5
        case .plane: return 1.5
        case .space: return 4
        case .return: return 2
        case .globe: return 1.25
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .character(let text): return text
        case .shift: return "Shift"
        case .backspace: return "Backspace"
        case .plane(_, let label): return label
        case .space: return "Space"
        case .return(let label): return label.capitalized
        case .globe: return "Next keyboard"
        }
    }
}

public struct KeyboardLayout: Sendable {
    public let rows: [[Key]]

    public static func layout(
        for plane: KeyboardPlane,
        hasGlobeKey: Bool,
        returnLabel: String = "return"
    ) -> KeyboardLayout {
        let bottomRow: [Key] = {
            var keys: [Key] = []
            switch plane {
            case .letters: keys.append(.plane(.numbers, label: "123"))
            case .numbers, .symbols: keys.append(.plane(.letters, label: "ABC"))
            }
            // The globe key is only shown when the system says another keyboard exists —
            // Apple requires it then, and showing a dead globe key otherwise is a lie.
            if hasGlobeKey { keys.append(.globe) }
            // Phase 3B: `123 · [globe] · space · return`, matching iOS and the reference
            // keyboard. The mic key is gone — dictation is now the Start pill in the row
            // above, because it is the product and not one key competing with letters.
            //
            // The `,` and `.` keys added on 2026-08-06 are gone with it, on Anthony's
            // instruction in the plan. Worth knowing if he misses them: they were added
            // because the Phase 3 review found the letters plane had none, and the double
            // space full stop only produces `.`, never `,`. Putting them back is one line.
            keys.append(.space)
            keys.append(.return(returnLabel))
            return keys
        }()

        switch plane {
        case .letters:
            return KeyboardLayout(rows: [
                "qwertyuiop".map { .character(String($0)) },
                "asdfghjkl".map { .character(String($0)) },
                [.shift] + "zxcvbnm".map { Key.character(String($0)) } + [.backspace],
                bottomRow
            ])
        case .numbers:
            return KeyboardLayout(rows: [
                "1234567890".map { .character(String($0)) },
                "-/:;()$&@\"".map { .character(String($0)) },
                [.plane(.symbols, label: "#+=")] + ".,?!'".map { Key.character(String($0)) } + [.backspace],
                bottomRow
            ])
        case .symbols:
            return KeyboardLayout(rows: [
                "[]{}#%^*+=".map { .character(String($0)) },
                "_\\|~<>€£¥•".map { .character(String($0)) },
                [.plane(.numbers, label: "123")] + ".,?!'".map { Key.character(String($0)) } + [.backspace],
                bottomRow
            ])
        }
    }
}

/// Shift behaves the way iOS users expect: tap for one capital, double-tap to lock.
public enum ShiftState: Sendable, Equatable {
    case off, oneShot, locked

    public mutating func tapped(withinDoubleTapWindow: Bool) {
        switch self {
        case .off: self = withinDoubleTapWindow ? .locked : .oneShot
        case .oneShot: self = withinDoubleTapWindow ? .locked : .off
        case .locked: self = .off
        }
    }

    /// Called after a character is typed. One-shot shift falls away; a lock persists.
    public mutating func consumedByCharacter() {
        if self == .oneShot { self = .off }
    }

    public var producesUppercase: Bool { self != .off }
}
