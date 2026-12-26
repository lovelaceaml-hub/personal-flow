import Foundation
import os

protocol RealtimeWebSocketConnection: Sendable {
    func sendText(_ text: String) async throws
    func sendData(_ data: Data) async throws
    func receiveText() async throws -> String
    /// Returns when the other side answered.
    func ping() async throws
    /// The answer of a service that did not open the connection, such as 401 for a wrong key.
    var refusedStatus: Int? { get }
    func close()
}

extension RealtimeWebSocketConnection {
    func sendData(_ data: Data) async throws {
        throw CloudError(code: "unsupported", message: "Live transcription sent something that could not be read.", retryable: false)
    }

    func ping() async throws {}
    var refusedStatus: Int? { nil }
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

    func ping() async throws {
        // The system may answer twice, for example when the task is cancelled after the answer.
        let isAnswered = OSAllocatedUnfairLock(initialState: false)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            task.sendPing { error in
                let isFirst = isAnswered.withLock { answered in
                    defer { answered = true }
                    return !answered
                }
                guard isFirst else { return }
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    var refusedStatus: Int? {
        guard let status = (task.response as? HTTPURLResponse)?.statusCode, status >= 400 else { return nil }
        return status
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
        // A live connection is one of the requests the relay knows, so this never fails for a family phone.
        let relayed = (try? FamilyRelay.turned(request)) ?? nil
        let task = session.webSocketTask(with: relayed ?? request)
        if relayed != nil { task.delegate = NoRedirects() }
        return URLSessionRealtimeWebSocketConnection(task: task)
    }
}
