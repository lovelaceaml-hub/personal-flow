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

/// The sound that waits for the socket, counted, so a connection that stands still cannot fill the memory.
/// Sound is never left out silently: a stream that reached its limit takes nothing more and is incomplete.
final class SoundIntake: @unchecked Sendable {
    enum Answer { case taken, full, becameFull }

    private let lock = NSLock()
    private let limit: Int
    private var waiting = 0
    private var reachedLimit = false
    private var accepted = 0
    private var rejected = 0

    /// 16 kHz mono PCM16.
    init(seconds: Double) { limit = Int(seconds * 32_000) }

    func take(_ bytes: Int) -> Answer {
        lock.withLock {
            if !reachedLimit, waiting + bytes <= limit {
                waiting += bytes
                return .taken
            }
            rejected += 1
            defer { reachedLimit = true }
            return reachedLimit ? .full : .becameFull
        }
    }

    func sent(_ bytes: Int) { lock.withLock { waiting -= bytes } }

    func record(accepted ok: Bool) {
        lock.withLock {
            if ok { accepted += 1 } else { rejected += 1 }
        }
    }

    var isFull: Bool { lock.withLock { reachedLimit } }

    /// For tests. Rejected ones mean the buffer is closed.
    var counts: (accepted: Int, rejected: Int) {
        lock.withLock { (accepted, rejected) }
    }
}
