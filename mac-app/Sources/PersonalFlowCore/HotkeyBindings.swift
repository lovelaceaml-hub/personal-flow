import Foundation

/// Virtual key codes, as reported by `CGEvent`/`NSEvent`. Proven on this Mac by the Phase 0A
/// spike (`spikes/macspike/spike-log.txt`).
public enum KeyCodes {
    /// Right Command. The dictation key — Wispr Flow owns Fn, so Fn is deliberately unbound.
    public static let rightCommand: UInt16 = 54
    /// Esc — cancels an in-flight dictation.
    public static let escape: UInt16 = 53
    /// Right Option. Double-tap = paste last dictation (Phase 1).
    /// HOLDING it is reserved for Phase 4's Command Mode, which is why the detector below
    /// only fires on a genuine tap-tap and never on a hold.
    public static let rightOption: UInt16 = 61
    /// Left-hand twins, listed so the tap can tell them apart and ignore them.
    public static let leftCommand: UInt16 = 55
    public static let leftOption: UInt16 = 58
}

/// Anthony's bindings live in the daemon's settings from Phase 2 on; until then these are
/// the defaults, in one place so changing them is a one-line edit.
public struct HotkeyBindings: Sendable, Equatable {
    public var dictate: UInt16
    public var cancel: UInt16
    public var pasteLast: UInt16

    public init(
        dictate: UInt16 = KeyCodes.rightCommand,
        cancel: UInt16 = KeyCodes.escape,
        pasteLast: UInt16 = KeyCodes.rightOption
    ) {
        self.dictate = dictate
        self.cancel = cancel
        self.pasteLast = pasteLast
    }

    public static let `default` = HotkeyBindings()
}

/// Recognises "tap the modifier twice, quickly" and — just as importantly — refuses to
/// recognise a HOLD as the first half of one. Pure, clock-free, injectable thresholds.
public struct DoubleTapDetector: Sendable, Equatable {
    /// A press shorter than this is a tap.
    public let holdThreshold: TimeInterval
    /// The second press must BEGIN within this of the first release.
    public let window: TimeInterval

    private var downAt: Timestamp?
    private var lastTapEndedAt: Timestamp?

    public init(holdThreshold: TimeInterval = 0.25, window: TimeInterval = 0.40) {
        self.holdThreshold = holdThreshold
        self.window = window
    }

    /// - Returns: true when this key-down completes a double-tap.
    public mutating func keyDown(at now: Timestamp) -> Bool {
        downAt = now
        guard let lastTapEndedAt, now - lastTapEndedAt <= window else { return false }
        // Consumed: a third tap has to start a fresh pair, so a nervous flurry of taps
        // cannot paste the same text three times.
        self.lastTapEndedAt = nil
        self.downAt = nil
        return true
    }

    public mutating func keyUp(at now: Timestamp) {
        defer { downAt = nil }
        guard let downAt, now - downAt < holdThreshold else {
            lastTapEndedAt = nil // it was a hold — Phase 4's gesture, not ours
            return
        }
        lastTapEndedAt = now
    }
}
