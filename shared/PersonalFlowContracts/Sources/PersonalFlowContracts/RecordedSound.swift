#if canImport(AVFoundation)
import AVFoundation
#endif
import Foundation

/// How much sound a saved recording holds. A transcriber given silence invents words, so this decides
/// whether "no speech" from the live service deserves a second opinion, and whether a Mac recording
/// that no live service heard is sent at all.
enum RecordedSound {
    /// Below this, the loudest sample of a recording is the room and not a voice. Measured on
    /// December 24, 2026 on the owner's Mac: 66 recordings that ended in words peaked between 0.044 and
    /// 0.475, and 7 that the live service called silent between 0.014 and 0.025. Lower it before a
    /// real voice is turned away, never raise it without measuring.
    static let quietPeak: Float = 0.025

    /// Long and loud enough to hold speech: a second of sound, a peak a voice reaches and an average
    /// level above a quiet room's.
    static func mayHoldSpeech(_ url: URL) -> Bool {
        guard let sound = measure(url) else { return false }
        return sound.seconds >= 1 && sound.peak >= quietPeak && sound.level >= 0.008
    }

    /// The loudest sample of a recording, from 0 to 1. Nil when the file cannot be read to its end or
    /// holds nothing to judge, so that "unknown" is never taken for silence.
    static func peak(_ url: URL) -> Float? {
        guard let sound = measure(url), sound.whole else { return nil }
        return sound.peak
    }

    private static func measure(_ url: URL) -> (seconds: Double, peak: Float, level: Double, whole: Bool)? {
        #if canImport(AVFoundation)
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384) else { return nil }
        var squares = 0.0, peak: Float = 0, frames = 0
        // Read in pieces: the keyboard has little memory.
        while file.framePosition < file.length, (try? file.read(into: buffer)) != nil,
              buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] {
            for index in 0..<Int(buffer.frameLength) {
                squares += Double(samples[index] * samples[index])
                peak = max(peak, abs(samples[index]))
            }
            frames += Int(buffer.frameLength)
        }
        guard frames > 0 else { return nil }
        return (Double(frames) / file.processingFormat.sampleRate, peak, (squares / Double(frames)).squareRoot(),
                Int64(frames) == file.length)
        #else
        return nil
        #endif
    }
}
