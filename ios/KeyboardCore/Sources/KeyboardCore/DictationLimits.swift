import Foundation

/// How long a recording may be, as a contract with the daemon rather than as a number
/// somewhere inside the keyboard.
///
/// It lives outside `#if os(iOS)` deliberately. Both values are agreements with
/// `daemon/app/consumer.py`, and the Phase 3B review found the agreement broken in the one
/// way a number buried in an iOS-only file will always be broken: nothing on the Mac could
/// see it, so nothing on the Mac could check it.
public enum DictationLimits {

    /// `max_audio_seconds` in the daemon's settings (`daemon/app/db.py`). Audio *longer*
    /// than this is refused with `audio_too_long`, which is `retryable: false` — so a
    /// recording that trips it is a dictation that can never be delivered.
    public static let daemonMaximumSeconds: Double = 240

    /// What the keyboard stops at. Under the daemon's limit on purpose: the cap is polled
    /// at 10 Hz, so aiming exactly at 240 produced 240.0–240.2 s files that the Mac then
    /// refused — four minutes of speech, stopped by our own cap and thrown out by the other
    /// end. Six seconds of headroom costs nothing and removes the whole failure.
    public static let maximumRecordingSeconds: Double = 234

    /// True once a recording has reached the keyboard's cap. The meter calls it on every tick, so the
    /// capture stops through the same path as Done (finalized and transcribed, not discarded).
    public static func reachedCap(elapsed: Double) -> Bool {
        elapsed >= maximumRecordingSeconds
    }

    /// Below this there is nothing to transcribe. Refusing locally is faster and truer than
    /// a round trip that comes back as an error.
    public static let minimumRecordingSeconds: Double = 0.35
}
