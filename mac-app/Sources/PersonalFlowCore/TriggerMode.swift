import Foundation

public enum TriggerMode: String, Sendable, Codable {
    case disabled
    case productionModifiers = "production_modifiers"
    case reservedTestChords = "reserved_test_chords"
}

public struct ChordFlags: OptionSet, Sendable, Equatable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let control = ChordFlags(rawValue: 1 << 0)
    public static let option = ChordFlags(rawValue: 1 << 1)
    public static let command = ChordFlags(rawValue: 1 << 2)
    public static let allModifiers: ChordFlags = [.control, .option, .command]
}

/// Pure recognition for the reserved hardware-test chords. AppKit translates raw event
/// flags into `ChordFlags`; this type never touches CGEvent or the real keyboard.
public struct ChordRecognizer: Sendable {
    public enum Event: Sendable, Equatable {
        case dictateDown
        case dictateUp
        case commandDown
        case commandUp
        case pasteLast
    }

    private enum HeldKey: Sendable {
        case dictate
        case command
    }

    private var heldKey: HeldKey?

    public init() {
        self.heldKey = nil
    }

    public mutating func recognize(
        keyCode: UInt16,
        flags: ChordFlags,
        isKeyDown: Bool,
        isAutorepeat: Bool
    ) -> Event? {
        let keys = ClientProfile.reservedChordKeyCodes

        if !isKeyDown {
            switch heldKey {
            case .some(.dictate) where keyCode == keys.dictate:
                heldKey = nil
                return .dictateUp
            case .some(.command) where keyCode == keys.command:
                heldKey = nil
                return .commandUp
            default:
                return nil
            }
        }

        guard !isAutorepeat, flags.isSuperset(of: .allModifiers) else { return nil }
        switch keyCode {
        case keys.dictate:
            guard heldKey == nil else { return nil }
            heldKey = .dictate
            return .dictateDown
        case keys.command:
            guard heldKey == nil else { return nil }
            heldKey = .command
            return .commandDown
        case keys.pasteLast:
            return .pasteLast
        default:
            return nil
        }
    }

    /// Completes a held D/E chord when the event tap was disabled while its key-up was lost.
    public mutating func releaseHeldKey() -> Event? {
        defer { heldKey = nil }
        switch heldKey {
        case .dictate: return .dictateUp
        case .command: return .commandUp
        case nil: return nil
        }
    }
}
