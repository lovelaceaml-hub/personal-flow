import Foundation

protocol RealtimeWebSocketConnection: Sendable {
    func sendText(_ text: String) async throws
    func sendData(_ data: Data) async throws
    func receiveText() async throws -> String
    func close()
}

extension RealtimeWebSocketConnection {
    func sendData(_ data: Data) async throws {
        throw CloudError(code: "unsupported", message: "Live transcription sent something that could not be read.", retryable: false)
    }
}

public protocol RealtimeTranscriptionStreamer: AnyObject, Sendable {
    func start() async
    nonisolated func enqueuePCM16_16kHz(_ data: Data)
    func finish(timeoutSeconds: TimeInterval) async throws -> TranscriptionResult
    func cancel()
}

public extension RealtimeTranscriptionStreamer {
    func finish() async throws -> TranscriptionResult {
        try await finish(timeoutSeconds: 4.0)
    }
}

protocol RealtimeWebSocketFactory: Sendable {
    func connect(request: URLRequest) -> any RealtimeWebSocketConnection
}

final class URLSessionRealtimeWebSocketConnection: RealtimeWebSocketConnection, @unchecked Sendable {
    private let task: URLSessionWebSocketTask

    init(task: URLSessionWebSocketTask) {
        self.task = task
        self.task.resume()
    }

    func sendText(_ text: String) async throws {
        try await task.send(.string(text))
    }

    func sendData(_ data: Data) async throws {
        try await task.send(.data(data))
    }

    func receiveText() async throws -> String {
        let msg = try await task.receive()
        switch msg {
        case .string(let s):
            return s
        case .data(let d):
            return String(data: d, encoding: .utf8) ?? ""
        @unknown default:
            return ""
        }
    }

    func close() {
        task.cancel(with: .normalClosure, reason: nil)
    }
}

struct URLSessionRealtimeWebSocketFactory: RealtimeWebSocketFactory {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func connect(request: URLRequest) -> any RealtimeWebSocketConnection {
        URLSessionRealtimeWebSocketConnection(task: session.webSocketTask(with: request))
    }
}
