import Foundation

/// Bounds a WebSocket send with a deadline. A send that never returns cannot hold a stream
/// open forever: the caller gets `stream_incomplete` at the deadline, and the stalled send is
/// cancelled on a best-effort basis. Used by the realtime streamers, which fail closed to the saved WAV.
enum BoundedSend {
    private final class Outcome: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<Void, Error>?

        func record(_ value: Result<Void, Error>) {
            lock.withLock { if result == nil { result = value } }
        }

        var value: Result<Void, Error>? {
            lock.withLock { result }
        }
    }

    static func run(
        timeout: TimeInterval,
        timeoutMessage: String,
        _ operation: @escaping @Sendable () async throws -> Void
    ) async throws {
        let outcome = Outcome()
        let task = Task {
            do {
                try await operation()
                outcome.record(.success(()))
            } catch {
                outcome.record(.failure(error))
            }
        }
        let deadline = Date().addingTimeInterval(max(0, timeout))
        while outcome.value == nil && Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        guard let result = outcome.value else {
            task.cancel()
            throw CloudError(code: "stream_incomplete", message: timeoutMessage, retryable: true)
        }
        try result.get()
    }
}

/// Test-visible record of whether each enqueued audio chunk was accepted by a live buffer.
/// Accepted chunks are buffered for the socket; rejected ones mean the buffer is closed.
final class ChunkIntakeProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var accepted = 0
    private var rejected = 0

    func record(accepted ok: Bool) {
        lock.withLock {
            if ok { accepted += 1 } else { rejected += 1 }
        }
    }

    var counts: (accepted: Int, rejected: Int) {
        lock.withLock { (accepted, rejected) }
    }
}
