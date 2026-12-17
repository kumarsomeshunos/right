import Foundation

/// Buffers captured audio and paces it onto the socket.
///
/// The capture callback fires on Core Audio's schedule; the socket wants steady ~100 ms chunks.
/// This sits between them. Lock-protected, so the audio thread can append without touching the
/// main actor — doing so traps.
nonisolated final class AudioQueue {

    /// Backlog cap: 2 seconds of 24 kHz mono Int16. If the socket stalls, old audio is dropped
    /// in preference to unbounded growth and latency.
    private static let maxBacklogBytes = 24_000 * 2 * 2

    private var pending = Data()
    private let lock = NSLock()

    /// Called from the capture thread.
    func append(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }

        pending.append(data)
        if pending.count > Self.maxBacklogBytes {
            pending.removeFirst(pending.count - Self.maxBacklogBytes)
        }
    }

    /// Returns everything buffered, or `nil` when there is nothing.
    func drain() -> Data? {
        lock.lock()
        defer { lock.unlock() }

        guard !pending.isEmpty else { return nil }
        defer { pending.removeAll(keepingCapacity: true) }
        return pending
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        pending.removeAll(keepingCapacity: true)
    }
}
