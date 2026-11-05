import AVFoundation
import Foundation
import Testing
@testable import KeyboardCore

/// Proves the claim the whole iPhone latency story rests on: the file this app writes is
/// **already** what the models want, so `daemon/app/audio.py` returns it untouched instead
/// of shelling out to ffmpeg.
///
/// The daemon's `is_target_wav` accepts exactly three things and rejects everything else:
///
/// ```python
/// handle.getnchannels() == 1
/// handle.getframerate() == 16000
/// handle.getsampwidth() == 2
/// ```
///
/// …and then checks that the frames the header promises are actually present. This test
/// writes a real file with the shipping settings and reads the header back byte by byte, so
/// a settings change that silently pushed every iPhone dictation onto the slow path would
/// fail here rather than show up as "the phone feels slower than the Mac".
@Suite("The recording format is the daemon's hot path, not ffmpeg's")
struct DictationAudioFormatTests {

    private func writeSampleFile(seconds: Double = 0.5) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pf-format-\(UUID().uuidString).wav")
        let file = try AVAudioFile(
            forWriting: url,
            settings: DictationAudioFormat.fileSettings,
            commonFormat: .pcmFormatInt16,
            interleaved: false
        )
        let format = try #require(DictationAudioFormat.processingFormat())
        let frames = AVAudioFrameCount(DictationAudioFormat.sampleRate * seconds)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        // A recognisable ramp rather than silence, so a byte-order or width mistake shows
        // up as wrong numbers instead of as more zeroes.
        if let channel = buffer.int16ChannelData?[0] {
            for index in 0..<Int(frames) { channel[index] = Int16(truncatingIfNeeded: index) }
        }
        try file.write(from: buffer)
        return url
    }

    /// Minimal RIFF/WAVE header reader — deliberately not AVFoundation, so this test checks
    /// the bytes on disk rather than asking the same framework that wrote them.
    private struct WaveHeader {
        let audioFormat: UInt16
        let channels: UInt16
        let sampleRate: UInt32
        let bitsPerSample: UInt16
        let dataBytes: UInt32
        let fileBytes: Int

        init(_ data: Data) throws {
            func u16(_ offset: Int) -> UInt16 {
                UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
            }
            func u32(_ offset: Int) -> UInt32 {
                UInt32(data[offset]) | UInt32(data[offset + 1]) << 8
                    | UInt32(data[offset + 2]) << 16 | UInt32(data[offset + 3]) << 24
            }
            #expect(data.prefix(4) == Data("RIFF".utf8))
            #expect(data[8..<12] == Data("WAVE".utf8))

            var cursor = 12
            var format: (UInt16, UInt16, UInt32, UInt16)?
            var dataSize: UInt32?
            while cursor + 8 <= data.count {
                let id = String(decoding: data[cursor..<(cursor + 4)], as: UTF8.self)
                let size = u32(cursor + 4)
                let body = cursor + 8
                if id == "fmt " {
                    format = (u16(body), u16(body + 2), u32(body + 4), u16(body + 14))
                } else if id == "data" {
                    dataSize = size
                }
                cursor = body + Int(size) + Int(size % 2)
            }
            let unwrapped = try #require(format)
            audioFormat = unwrapped.0
            channels = unwrapped.1
            sampleRate = unwrapped.2
            bitsPerSample = unwrapped.3
            dataBytes = try #require(dataSize)
            fileBytes = data.count
        }
    }

    @Test("mono, 16 kHz, 16-bit little-endian PCM — the three things the daemon checks")
    func matchesTheDaemonsAcceptedFormat() throws {
        let url = try writeSampleFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let header = try WaveHeader(try Data(contentsOf: url))

        #expect(header.audioFormat == 1)          // 1 == uncompressed PCM
        #expect(header.channels == 1)             // getnchannels() == 1
        #expect(header.sampleRate == 16_000)      // getframerate() == 16000
        #expect(header.bitsPerSample == 16)       // getsampwidth() == 2
    }

    @Test("the frames the header promises are really in the file")
    func headerDoesNotOverstateTheAudio() throws {
        // The other half of is_target_wav. A WAV truncated by a crash keeps a valid-looking
        // header advertising frames that were never written; the daemon detects that and
        // routes the file through ffmpeg to salvage it. A file we write must never need it.
        let url = try writeSampleFile(seconds: 1.0)
        defer { try? FileManager.default.removeItem(at: url) }
        let header = try WaveHeader(try Data(contentsOf: url))

        #expect(header.dataBytes == 16_000 * 2)   // one second, mono, two bytes a frame
        #expect(header.fileBytes >= Int(header.dataBytes) + 44)
    }

    @Test("the in-memory format and the file settings agree")
    func processingFormatMatchesFileSettings() throws {
        // If these drift, AVAudioFile silently converts on every single write — the audio
        // still sounds right, so nothing looks broken, and every dictation pays for it.
        let format = try #require(DictationAudioFormat.processingFormat())
        #expect(format.sampleRate == DictationAudioFormat.fileSettings[AVSampleRateKey] as? Double)
        #expect(Int(format.channelCount) == DictationAudioFormat.fileSettings[AVNumberOfChannelsKey] as? Int)
        #expect(format.commonFormat == .pcmFormatInt16)
        #expect(DictationAudioFormat.fileSettings[AVLinearPCMIsFloatKey] as? Bool == false)
        #expect(DictationAudioFormat.fileSettings[AVLinearPCMIsBigEndianKey] as? Bool == false)
    }
}
