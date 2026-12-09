import Foundation
import Testing
@testable import PersonalFlowContracts

@Suite("Multipart encoding")
struct MultipartTests {

    private func decoded(_ form: MultipartFormData) -> String {
        String(decoding: form.encoded(), as: UTF8.self)
    }

    @Test("the body is terminated with the closing boundary")
    func closesTheBody() throws {
        var form = MultipartFormData(boundary: "BOUNDARY")
        form.addField(name: "a", value: "1")
        #expect(decoded(form).hasSuffix("--BOUNDARY--\r\n"))
        #expect(form.contentType == "multipart/form-data; boundary=BOUNDARY")
    }

    @Test("binary audio survives encoding byte for byte")
    func doesNotCorruptBinary() throws {
        // Raw PCM contains every byte value including 0x00 and 0x0D0A. Encoding it as
        // anything other than bytes would corrupt the audio silently — the transcript
        // would just be wrong, with nothing to point at.
        let audio = Data((0...255).map { UInt8($0) })
        var form = MultipartFormData(boundary: "B")
        form.addFile(name: "audio", filename: "a.wav", mimeType: "audio/wav", data: audio)
        let encoded = form.encoded()

        let header = Data("Content-Type: audio/wav\r\n\r\n".utf8)
        let start = try #require(encoded.range(of: header)).upperBound
        #expect(encoded.subdata(in: start..<(start + audio.count)) == audio)
    }

    @Test("mime type follows the audio file extension")
    func mimeTypes() {
        #expect(MultipartFormData.mimeType(for: "a.wav") == "audio/wav")
        #expect(MultipartFormData.mimeType(for: "a.m4a") == "audio/mp4")
        #expect(MultipartFormData.mimeType(for: "a.WAV") == "audio/wav")
        #expect(MultipartFormData.mimeType(for: "a.bin") == "application/octet-stream")
    }
}
