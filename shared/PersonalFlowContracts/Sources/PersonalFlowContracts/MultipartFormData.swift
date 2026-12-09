import Foundation

/// Multipart upload body for cloud transcription.
public struct MultipartFormData: Sendable {
    public let boundary: String
    private var parts: [Data] = []

    public init(boundary: String = "pf-\(UUID().uuidString)") {
        self.boundary = boundary
    }

    public var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    public mutating func addField(name: String, value: String) {
        var part = Data()
        part.append(Data("--\(boundary)\r\n".utf8))
        part.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
        part.append(Data(value.utf8))
        part.append(Data("\r\n".utf8))
        parts.append(part)
    }

    public mutating func addFile(name: String, filename: String, mimeType: String, data: Data) {
        var part = Data()
        part.append(Data("--\(boundary)\r\n".utf8))
        part.append(Data(
            "Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n".utf8
        ))
        part.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        part.append(data)
        part.append(Data("\r\n".utf8))
        parts.append(part)
    }

    public func encoded() -> Data {
        var body = Data()
        parts.forEach { body.append($0) }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return body
    }

    static func mimeType(for filename: String) -> String {
        switch (filename as NSString).pathExtension.lowercased() {
        case "wav": return "audio/wav"
        case "m4a", "mp4": return "audio/mp4"
        case "caf": return "audio/x-caf"
        default: return "application/octet-stream"
        }
    }
}
