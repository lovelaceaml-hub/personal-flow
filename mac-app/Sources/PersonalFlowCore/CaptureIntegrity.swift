import Foundation

/// Did the microphone stay with us for the whole recording?
///
/// When the input device vanishes mid-dictation (AirPods out, USB mic unplugged) Core
/// Audio reports a 0 Hz input format and the engine stops. Before 2026-11-30 the recorder
/// just returned and waited; if no new device appeared, `stopAndFinalize` handed over the
/// audio captured up to the unplug as if it were the whole dictation (adversarial review,
/// 2026-11-30). This tracks the loss so the shell can refuse a truncated recording.
///
/// A short hop (AirPods out → built-in mic within `maxRecoveredGap`) keeps the dictation:
/// that is the route switch the recorder was built to survive. A longer gap, or a device
/// that never came back, marks the capture incomplete.
public struct CaptureIntegrity: Equatable, Sendable {

    public enum Verdict: Equatable, Sendable {
        case complete
        /// The device dropped and came back quickly; audio is continuous enough to use.
        case recoveredWithGap(seconds: TimeInterval)
        /// Speech was lost: the device never came back, or was gone too long.
        case incomplete(reason: Reason)
    }

    public enum Reason: String, Equatable, Sendable {
        case inputDeviceLost = "input_device_lost"
        case gapTooLong = "input_gap_too_long"
    }

    public static let maxRecoveredGap: TimeInterval = 1.5

    private var lostAt: Timestamp?
    private var longestGap: TimeInterval = 0

    public init() {}

    public var isDeviceLost: Bool { lostAt != nil }

    public mutating func deviceLost(at now: Timestamp) {
        if lostAt == nil { lostAt = now }
    }

    public mutating func deviceRecovered(at now: Timestamp) {
        guard let lostAt else { return }
        longestGap = max(longestGap, max(0, now - lostAt))
        self.lostAt = nil
    }

    public func verdict() -> Verdict {
        if lostAt != nil { return .incomplete(reason: .inputDeviceLost) }
        if longestGap > Self.maxRecoveredGap { return .incomplete(reason: .gapTooLong) }
        if longestGap > 0 { return .recoveredWithGap(seconds: longestGap) }
        return .complete
    }
}
