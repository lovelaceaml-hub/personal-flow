import Foundation

/// Local-only choices. Modifier-only dictation bindings remain independent.
public enum TransformShortcutPreference: String, CaseIterable, Codable, Sendable {
    case disabled, controlOptionShiftT, controlOptionShiftY, controlOptionShiftU

    public var title: String {
        switch self {
        case .disabled: "Disabled"
        case .controlOptionShiftT: "Control Option Shift T"
        case .controlOptionShiftY: "Control Option Shift Y"
        case .controlOptionShiftU: "Control Option Shift U"
        }
    }

    /// ANSI virtual key codes. A nil key never registers a global hotkey.
    public var keyCode: UInt32? {
        switch self {
        case .disabled: nil
        case .controlOptionShiftT: 17
        case .controlOptionShiftY: 16
        case .controlOptionShiftU: 32
        }
    }
}
