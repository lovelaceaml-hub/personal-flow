#if canImport(AVFoundation)
import AVFoundation
#endif
import Foundation

/// Whether a saved recording is long and loud enough to hold speech. Decides if "no speech" from the
/// live service deserves a second opinion: a transcriber given silence invents words.
enum RecordedSound {
    static func mayHoldSpeech(_ url: URL) -> Bool {
        #if canImport(AVFoundation)
        guard let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_384) else { return false }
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
        return Double(frames) >= file.processingFormat.sampleRate
            && peak >= 0.025 && (squares / Double(frames)).squareRoot() >= 0.008
        #else
        return false
        #endif
    }
}
