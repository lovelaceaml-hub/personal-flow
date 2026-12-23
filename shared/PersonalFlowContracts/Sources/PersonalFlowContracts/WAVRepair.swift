import Foundation

/// Fixes the size fields of a PCM WAV whose writer never finished it.
///
/// Both recorders write the header first and correct its sizes only when the file is closed
/// (`AVAudioFile` on the Mac, `WebMicRecorder.closeFile` on iPhone). If the app crashes or is
/// killed mid-dictation, the audio is on disk but the header still says the file is empty, so
/// players and transcription services see nothing. This sets the sizes to what is really there.
public enum WAVRepair {
    struct Info: Equatable {
        let durationMS: Int
        let dataBytes: Int
        let repaired: Bool
    }

    /// Seconds of audio after repairing a file its recorder never closed, or nil when unreadable.
    public static func repairedSeconds(_ url: URL) -> Double? {
        repairIfUnfinished(url).map { Double($0.durationMS) / 1000 }
    }

    /// Returns what the file holds after any repair, or nil when it is not a PCM WAV this can read.
    /// A finished file is left untouched.
    static func repairIfUnfinished(_ url: URL) -> Info? {
        guard let handle = try? FileHandle(forUpdating: url) else { return nil }
        defer { try? handle.close() }
        guard let fileLength = try? handle.seekToEnd(), fileLength >= 44, fileLength <= UInt64(UInt32.max) else { return nil }
        try? handle.seek(toOffset: 0)
        // The header and any chunks before the audio are small; read enough to find "data".
        guard let head = try? handle.read(upToCount: Int(min(fileLength, 64 * 1024))),
              head.count >= 44,
              ascii(head, 0) == "RIFF", ascii(head, 8) == "WAVE" else { return nil }

        var offset = 12
        var bytesPerSecond = 0
        var blockAlign = 0
        while offset + 8 <= head.count {
            let id = ascii(head, offset)
            let size = Int(uint32(head, offset + 4))
            let body = offset + 8
            if id == "fmt " {
                guard body + 16 <= head.count else { return nil }
                bytesPerSecond = Int(uint32(head, body + 8))
                blockAlign = Int(uint16(head, body + 12))
            } else if id == "data" {
                guard bytesPerSecond > 0, blockAlign > 0 else { return nil }
                let available = Int(fileLength) - body
                let actual = available - available % blockAlign
                let declaredIsWrong: Bool
                if size == 0 || size == Int(UInt32.max) || size > available {
                    declaredIsWrong = true
                } else if size < actual {
                    // Bytes after the declared end: a real trailing chunk, or audio the header
                    // never counted. Only the second is repaired.
                    let next = body + size + (size % 2)
                    declaredIsWrong = !looksLikeChunk(handle: handle, at: next, fileLength: Int(fileLength))
                } else {
                    declaredIsWrong = false
                }
                guard declaredIsWrong else {
                    return Info(durationMS: size * 1000 / bytesPerSecond, dataBytes: size, repaired: false)
                }
                var riff = UInt32(body + actual - 8).littleEndian
                var data = UInt32(actual).littleEndian
                do {
                    try handle.seek(toOffset: 4)
                    try handle.write(contentsOf: Data(bytes: &riff, count: 4))
                    try handle.seek(toOffset: UInt64(offset + 4))
                    try handle.write(contentsOf: Data(bytes: &data, count: 4))
                    try handle.synchronize()
                } catch {
                    return nil
                }
                return Info(durationMS: actual * 1000 / bytesPerSecond, dataBytes: actual, repaired: true)
            }
            offset = body + size + (size % 2)
        }
        return nil
    }

    private static func looksLikeChunk(handle: FileHandle, at offset: Int, fileLength: Int) -> Bool {
        guard offset + 8 <= fileLength,
              (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let bytes = try? handle.read(upToCount: 8), bytes.count == 8 else { return false }
        let id = bytes.prefix(4)
        guard id.allSatisfy({ (0x20...0x7E).contains($0) }) else { return false }
        return Int(uint32(bytes, 4)) <= fileLength - offset - 8
    }

    private static func ascii(_ data: Data, _ at: Int) -> String {
        guard at + 4 <= data.count else { return "" }
        let start = data.startIndex + at
        return String(decoding: data[start..<start + 4], as: UTF8.self)
    }

    private static func uint32(_ data: Data, _ at: Int) -> UInt32 {
        let s = data.startIndex + at
        return UInt32(data[s]) | UInt32(data[s + 1]) << 8 | UInt32(data[s + 2]) << 16 | UInt32(data[s + 3]) << 24
    }

    private static func uint16(_ data: Data, _ at: Int) -> UInt16 {
        let s = data.startIndex + at
        return UInt16(data[s]) | UInt16(data[s + 1]) << 8
    }
}
