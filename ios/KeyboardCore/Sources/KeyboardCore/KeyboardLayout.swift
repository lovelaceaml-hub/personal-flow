import Foundation

/// The English QWERTY layout, built directly on Apple's keyboard APIs.
///
/// There is no third-party keyboard dependency because of the KeyboardKit licence
/// (`spikes/keyboardkit-license/VERDICT.md`), so the layout is ours. Pure data with no UIKit import, which is what makes it testable on the
/// Mac with `swift test` — no simulator needed.
enum KeyboardPlane: String, Sendable, CaseIterable {
    case letters, numbers, symbols
}

enum Key: Sendable, Equatable {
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
    case emoji
    case dictation
}

struct KeyboardLayout: Sendable {
    let rows: [[Key]]

    static func layout(
        for plane: KeyboardPlane,
        hasGlobeKey: Bool,
        returnLabel: String = "return",
        arrangement: KeyboardArrangement = .standard
    ) -> KeyboardLayout {
        let bottomRow: [Key] = {
            var keys: [Key] = []
            switch plane {
            case .letters: keys.append(.plane(.numbers, label: "123"))
            case .numbers, .symbols: keys.append(.plane(.letters, label: "ABC"))
            }
            // On phones that supply a system switcher below the keyboard, avoid a duplicate.
            if hasGlobeKey { keys.append(.globe) }
            keys.append(.emoji)
            keys.append(.space)
            // Apple keeps its microphone beside Return there. Everywhere else it is above the keys.
            if arrangement != .standard { keys.append(.dictation) }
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
enum ShiftState: Sendable, Equatable {
    case off, oneShot, locked

    mutating func tapped(withinDoubleTapWindow: Bool) {
        switch self {
        case .off: self = withinDoubleTapWindow ? .locked : .oneShot
        case .oneShot: self = withinDoubleTapWindow ? .locked : .off
        case .locked: self = .off
        }
    }

    /// Called after a character is typed. One-shot shift falls away; a lock persists.
    mutating func consumedByCharacter() {
        if self == .oneShot { self = .off }
    }
}
