import Foundation

public enum SmokeAckPolicy {
    public static let historyLimit = 20
    public static let maxAckAge: TimeInterval = 24 * 60 * 60

    /// Appends `nonce` to `history` (dropping the oldest entries beyond `historyLimit`); ignores empty nonces and duplicates.
    public static func appending(_ nonce: String, to history: [String]) -> [String] {
        guard !nonce.isEmpty, !history.contains(nonce) else { return Array(history.suffix(historyLimit)) }
        return Array((history + [nonce]).suffix(historyLimit))
    }

    /// True only when the acknowledgement is recent, for a nonce this app issued, and not implausibly from the future.
    public static func ackMatches(
        ackNonce: String?,
        ackedAt: Date?,
        now: Date,
        history: [String]
    ) -> Bool {
        guard let ackNonce, !ackNonce.isEmpty else { return false }
        guard history.contains(ackNonce), let ackedAt else { return false }
        let age = now.timeIntervalSince(ackedAt)
        return age <= maxAckAge && age >= -5 * 60
    }
}
