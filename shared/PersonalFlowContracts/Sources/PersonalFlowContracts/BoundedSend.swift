import Foundation

/// Bounds a WebSocket send with a deadline. A send that never returns cannot hold a stream
/// open forever: the caller gets `stream_incomplete` at the deadline, and the stalled send is
/// cancelled on a best-effort basis. Used by the realtime streamers, which fail closed to the saved WAV.
enum BoundedSend {
    private final class Outcome<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<Value, Error>?

        func record(_ value: Result<Value, Error>) {
            lock.withLock { if result == nil { result = value } }
        }

        var value: Result<Value, Error>? {
            lock.withLock { result }
        }
    }

    static func run<Value: Sendable>(
        timeout: TimeInterval,
        timeoutMessage: String,
        _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        let outcome = Outcome<Value>()
        let task = Task {
            do {
                outcome.record(.success(try await operation()))
            } catch {
                outcome.record(.failure(error))
            }
        }
        defer { task.cancel() }

        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(max(0, timeout))
        while outcome.value == nil && clock.now < deadline {
            try await clock.sleep(until: min(deadline, clock.now + .milliseconds(5)))
        }
        try Task.checkCancellation()
        guard let result = outcome.value else {
            throw CloudError(code: "stream_incomplete", message: timeoutMessage, retryable: true)
        }
        return try result.get()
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
