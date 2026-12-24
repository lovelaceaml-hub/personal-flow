import Foundation

public enum KeyCodes {
    public static let fnGlobe: UInt16 = 63
    public static let fnGlobeAppleSilicon: UInt16 = 179
    public static let rightCommand: UInt16 = 54
    public static let escape: UInt16 = 53
    public static let rightOption: UInt16 = 61
    public static let rightControl: UInt16 = 62
    public static let rightShift: UInt16 = 60
}

public enum TriggerBinding: Codable, Sendable, Equatable, Hashable {
    case fnGlobe
    case rightCommand
    case rightOption
    case rightControl
    case rightShift
    case mouseButton(Int)

    public var displayName: String {
        switch self {
        case .fnGlobe: return "Fn / Globe"
        case .rightCommand: return "Right Command (⌘)"
        case .rightOption: return "Right Option (⌥)"
        case .rightControl: return "Right Control (⌃)"
        case .rightShift: return "Right Shift (⇧)"
        case .mouseButton(let btn): return "Mouse Button \(btn)"
        }
    }

    /// Whether one tap of it alone can be told apart from its other uses.
    public var canBeTapped: Bool {
        switch self {
        case .fnGlobe, .mouseButton: false
        case .rightCommand, .rightOption, .rightControl, .rightShift: true
        }
    }

    public func matchesKeyCode(_ code: UInt16) -> Bool {
        switch self {
        case .fnGlobe: return code == KeyCodes.fnGlobe || code == KeyCodes.fnGlobeAppleSilicon
        case .rightCommand: return code == KeyCodes.rightCommand
        case .rightOption: return code == KeyCodes.rightOption
        case .rightControl: return code == KeyCodes.rightControl
        case .rightShift: return code == KeyCodes.rightShift
        case .mouseButton: return false
        }
    }
}

public struct HotkeyBindings: Codable, Sendable, Equatable {
    public var dictate: TriggerBinding
    public var commandAndPaste: TriggerBinding
    public var cancelKeyCode: UInt16

    public init(
        dictate: TriggerBinding = .fnGlobe,
        commandAndPaste: TriggerBinding = .rightOption,
        cancelKeyCode: UInt16 = KeyCodes.escape
    ) {
        self.dictate = dictate
        self.commandAndPaste = commandAndPaste
        self.cancelKeyCode = cancelKeyCode
    }

    public static let `default` = HotkeyBindings()
}

/// Recognises "tap the modifier twice, quickly" on the SECOND key-UP so a tap-then-hold
/// never fires a double-tap before becoming a hold.
public struct DoubleTapDetector: Sendable, Equatable {
    public let holdThreshold: TimeInterval
    public let window: TimeInterval

    private var downAt: Timestamp?
    private var lastTapEndedAt: Timestamp?
    private var pressCouldCompletePair = false

    public init(holdThreshold: TimeInterval = 0.25, window: TimeInterval = 0.40) {
        self.holdThreshold = holdThreshold
        self.window = window
    }

    public mutating func keyDown(at now: Timestamp) {
        downAt = now
        pressCouldCompletePair = lastTapEndedAt.map { now - $0 <= window } ?? false
    }

    public mutating func interrupt() {
        downAt = nil
        lastTapEndedAt = nil
        pressCouldCompletePair = false
    }

    public mutating func keyUp(at now: Timestamp) -> Bool {
        defer { downAt = nil }
        guard let downAt, now - downAt < holdThreshold else {
            lastTapEndedAt = nil
            pressCouldCompletePair = false
            return false
        }
        if pressCouldCompletePair {
            lastTapEndedAt = nil
            pressCouldCompletePair = false
            return true
        }
        lastTapEndedAt = now
        return false
    }
}

/// Whether Paste Last should Backtrack (replace the text with the raw transcript) because that dictation
/// went into an app less than `window` seconds ago. Each paste can be taken back once.
public struct BacktrackWindow: Sendable, Equatable {
    public let window: TimeInterval
    private var lastPasteAt: Timestamp?
    private var lastPastedRequestID: UUID?

    public init(window: TimeInterval = 4.0) {
        self.window = window
    }

    public mutating func pasted(requestID: UUID, at now: Timestamp) {
        lastPasteAt = now
        lastPastedRequestID = requestID
    }

    public mutating func take(requestID: UUID, at now: Timestamp) -> Bool {
        guard let lastPasteAt, lastPastedRequestID == requestID, now - lastPasteAt <= window else { return false }
        reset()
        return true
    }

    public mutating func reset() {
        lastPasteAt = nil
        lastPastedRequestID = nil
    }
}
