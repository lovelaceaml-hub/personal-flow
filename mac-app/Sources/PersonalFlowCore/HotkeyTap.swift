import Foundation

/// What to do about the system event tap, checked every couple of seconds. macOS can switch a tap
/// off without telling the app, and turning Accessibility off and on leaves the old tap dead.
public enum HotkeyTap {
    public enum Action: Equatable, Sendable { case none, start, restart, stop }

    public static func action(granted: Bool, hasTap: Bool, enabled: Bool) -> Action {
        switch (granted, hasTap) {
        case (true, false): return .start
        case (true, true): return enabled ? .none : .restart
        case (false, true): return .stop
        case (false, false): return .none
        }
    }

    /// When a key event really happened, in the same seconds as `ProcessInfo.systemUptime`.
    ///
    /// A busy main thread delivers key events late. Measuring a press by when it was delivered
    /// turns a quick tap into a hold. Events carry nanoseconds on some Macs and clock ticks on
    /// others, so use whichever reading lands just before now, and otherwise fall back to now.
    public static func eventTime(raw: UInt64, ticksToNanoseconds: Double, now: Timestamp) -> Timestamp {
        for seconds in [Double(raw) / 1e9, Double(raw) * ticksToNanoseconds / 1e9]
        where seconds <= now + 0.05 && now - seconds < 10 {
            return min(seconds, now)
        }
        return now
    }
}
