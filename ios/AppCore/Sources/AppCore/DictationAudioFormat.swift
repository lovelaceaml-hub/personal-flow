import AVFoundation
import Foundation

/// The one definition of what a dictation recording is on disk.
///
/// `daemon/app/audio.py::is_target_wav` accepts exactly three things — 1 channel,
/// 16000 Hz, 2 bytes per sample — and anything else is handed to ffmpeg. Matching it means
/// an iPhone dictation takes the same hot path the Mac app takes, so the Mac spends its
/// time transcribing instead of transcoding.
///
/// It lives outside the `#if os(iOS)` blocks on purpose: the settings are the contract with
/// the daemon, and a contract that can only be checked on a phone is a contract nobody
/// checks. `DictationAudioFormatTests` writes a real file with these settings on the Mac
/// and reads the resulting header back byte by byte.
public enum DictationAudioFormat {

    public static let sampleRate: Double = 16_000
    public static let channels: AVAudioChannelCount = 1
    public static let bitDepth = 16

    /// Passed to `AVAudioFile(forWriting:settings:)`.
    public static var fileSettings: [String: Any] {
        [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: Int(channels),
            AVLinearPCMBitDepthKey: bitDepth,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
    }

    /// The in-memory format buffers are converted to before being written. Must agree with
    /// `fileSettings`, or `AVAudioFile` quietly converts a second time on every write.
    public static func processingFormat() -> AVAudioFormat? {
        AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: false
        )
    }
}
