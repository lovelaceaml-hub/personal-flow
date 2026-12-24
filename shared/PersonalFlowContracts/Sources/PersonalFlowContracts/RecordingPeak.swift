#if canImport(AVFoundation)
import AVFoundation
#endif
import Foundation

extension RecordedSound {
    /// Below this, the loudest sample of a Mac recording is the room and not a voice. Measured on
    /// December 24, 2026 on the owner's Mac: 66 recordings that ended in words peaked between 0.044 and
    /// 0.475, and 7 that the live service called silent between 0.014 and 0.025. `mayHoldSpeech` asks
    /// for the same peak. Lower it before a real voice is turned away, never raise it without measuring.
    static let quietPeak: Float = 0.025

    /// The loudest sample of a recording, from 0 to 1. Nil when the file cannot be read or holds
    /// nothing to judge, so that "unknown" is never taken for silence.
    static func peak(_ url: URL) -> Float? {
        #if canImport(AVFoundation)
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384) else { return nil }
        var peak: Float = 0, frames = 0
        // Read in pieces, as `mayHoldSpeech` does: the keyboard has little memory.
        while file.framePosition < file.length, (try? file.read(into: buffer)) != nil,
              buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] {
            for index in 0..<Int(buffer.frameLength) { peak = max(peak, abs(samples[index])) }
            frames += Int(buffer.frameLength)
        }
        return frames > 0 ? peak : nil
        #else
        return nil
        #endif
    }
}
