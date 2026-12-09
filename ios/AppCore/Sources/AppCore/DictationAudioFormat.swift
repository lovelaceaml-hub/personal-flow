import AVFoundation
import Foundation

/// The PCM WAV format written by the in-app recorder.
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
