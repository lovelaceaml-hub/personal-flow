import Foundation
import CryptoKit

public struct MeetingAlertPolicy: Sendable {
    public var lookAhead: TimeInterval = 15 * 60
    public var noticeLead: TimeInterval = 5 * 60

    public init() {}

    public func isUpcoming(start: Date, now: Date) -> Bool {
        let remaining = start.timeIntervalSince(now)
        return remaining > 0 && remaining <= lookAhead
    }

    public func shouldNotify(start: Date, now: Date, notified: Bool) -> Bool {
        !notified && isUpcoming(start: start, now: now) && start.timeIntervalSince(now) <= noticeLead
    }

    /// Recurring events share an identifier, so include the occurrence start.
    public func occurrenceKey(eventID: String, start: Date) -> String {
        let input = "\(eventID)|\(Int64(start.timeIntervalSince1970 * 1000))"
        return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
