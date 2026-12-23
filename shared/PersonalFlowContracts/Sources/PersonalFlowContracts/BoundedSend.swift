import Foundation

/// Bounds a WebSocket send with a deadline. A send that never returns cannot hold a stream
/// open forever: the caller gets `stream_incomplete` at the deadline, and the stalled send is
/// cancelled on a best-effort basis. Used by the realtime streamers, which fail closed to the saved WAV.
enum BoundedSend {
    static func run<Value: Sendable>(
        timeout: TimeInterval,
        timeoutCode: String = "stream_incomplete",
        timeoutMessage: String,
        _ operation: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        // A task group would wait for an uncooperative socket before returning.
        // Wake the caller on the first result and cancel the other task without joining it.
        guard timeout > 0 else {
            throw CloudError(code: timeoutCode, message: timeoutMessage, retryable: true)
        }
        let deadline = ContinuousClock.now + .seconds(timeout)
        let (results, continuation) = AsyncStream.makeStream(
            of: Result<Value, Error>.self, bufferingPolicy: .bufferingOldest(1)
        )
        let operationTask = Task {
            do {
                try Task.checkCancellation()
                continuation.yield(.success(try await operation()))
            } catch {
                continuation.yield(.failure(error))
            }
        }
        let timer = Task {
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            continuation.yield(.failure(CloudError(
                code: timeoutCode, message: timeoutMessage, retryable: true
            )))
        }
        defer {
            continuation.finish()
            timer.cancel()
            operationTask.cancel()
        }
        var iterator = results.makeAsyncIterator()
        guard let result = await iterator.next() else { throw CancellationError() }
        try Task.checkCancellation()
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
