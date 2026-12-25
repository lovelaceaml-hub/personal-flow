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
        case .mouseButton(let button): return ClickTrigger.mouse(button).displayName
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

/// What a mouse button or mapped shortcut does.
public enum ClickPurpose: Sendable, CaseIterable {
    case dictate
    /// Listens for one command for the Mac.
    case control
}

public struct HotkeyBindings: Codable, Sendable, Equatable {
    public var dictate: TriggerBinding
    /// One click starts, the next stops. Works next to the dictation key.
    public var clickToDictate: ClickTrigger?
    /// Does what a double click of `clickToDictate` does, with one press.
    public var controlMac: ClickTrigger?
    public var commandAndPaste: TriggerBinding
    public var cancelKeyCode: UInt16

    public init(
        dictate: TriggerBinding = .fnGlobe,
        clickToDictate: ClickTrigger? = nil,
        controlMac: ClickTrigger? = nil,
        commandAndPaste: TriggerBinding = .rightOption,
        cancelKeyCode: UInt16 = KeyCodes.escape
    ) {
        self.dictate = dictate
        self.clickToDictate = clickToDictate
        self.controlMac = controlMac
        self.commandAndPaste = commandAndPaste
        self.cancelKeyCode = cancelKeyCode
    }

    private enum CodingKeys: String, CodingKey {
        case dictate, clickToDictate, controlMac, commandAndPaste, cancelKeyCode
        /// Build 30 kept the number of the mouse button here.
        case dictateMouseButton
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dictate = try c.decode(TriggerBinding.self, forKey: .dictate)
        // One trigger this version cannot read must not take the other keys with it.
        clickToDictate = (try? c.decodeIfPresent(ClickTrigger.self, forKey: .clickToDictate))
            ?? (try? c.decodeIfPresent(Int.self, forKey: .dictateMouseButton)).map(ClickTrigger.mouse)
        controlMac = try? c.decodeIfPresent(ClickTrigger.self, forKey: .controlMac)
        commandAndPaste = try c.decode(TriggerBinding.self, forKey: .commandAndPaste)
        cancelKeyCode = try c.decode(UInt16.self, forKey: .cancelKeyCode)
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(dictate, forKey: .dictate)
        try c.encodeIfPresent(clickToDictate, forKey: .clickToDictate)
        try c.encodeIfPresent(controlMac, forKey: .controlMac)
        try c.encode(commandAndPaste, forKey: .commandAndPaste)
        try c.encode(cancelKeyCode, forKey: .cancelKeyCode)
    }

    /// What a mouse button does. One chosen as the dictation key in an older version is a click trigger too.
    public func purpose(ofButton button: Int) -> ClickPurpose? {
        if clickToDictate == .mouse(button) || dictate == .mouseButton(button) { return .dictate }
        return controlMac == .mouse(button) ? .control : nil
    }

    public var clickButtons: Set<Int> {
        var buttons: Set<Int> = []
        for case .mouse(let button)? in [clickToDictate, controlMac] { buttons.insert(button) }
        if case .mouseButton(let button) = dictate { buttons.insert(button) }
        return buttons
    }

    public func trigger(for purpose: ClickPurpose) -> ClickTrigger? {
        switch purpose {
        case .dictate: clickToDictate
        case .control: controlMac
        }
    }

    /// Whether something other than `purpose` uses this trigger, with the mouse keys of older versions.
    public func isUsed(_ trigger: ClickTrigger, besides purpose: ClickPurpose) -> Bool {
        if ClickPurpose.allCases.contains(where: { $0 != purpose && self.trigger(for: $0) == trigger }) { return true }
        guard case .mouse(let button) = trigger else { return false }
        return commandAndPaste == .mouseButton(button) || (purpose == .control && dictate == .mouseButton(button))
    }

    public mutating func setTrigger(_ trigger: ClickTrigger?, for purpose: ClickPurpose) {
        switch purpose {
        case .dictate: clickToDictate = trigger
        case .control: controlMac = trigger
        }
    }

    public func chord(for purpose: ClickPurpose) -> KeyChord? {
        if case .keys(let chord) = trigger(for: purpose) { chord } else { nil }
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
