import AVFoundation
import Foundation

/// The PCM WAV format written by the in-app recorder.
enum DictationAudioFormat {

    static let sampleRate: Double = 16_000
    static let channels: AVAudioChannelCount = 1
    static let bitDepth = 16

    /// Passed to `AVAudioFile(forWriting:settings:)`.
    static var fileSettings: [String: Any] {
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
    static func processingFormat() -> AVAudioFormat? {
        AVAudioFormat(
            commonFormat: .pcmFormatInt16,
            sampleRate: sampleRate,
            channels: channels,
            interleaved: false
        )
    }
}
