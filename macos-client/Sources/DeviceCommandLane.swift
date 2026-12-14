import Foundation

/// Serializes all asynchronous RFCOMM Port 10 hardware transactions end-to-end
/// (write + hardware settle + verified readback) so rapid clicks never collide or drop.
actor DeviceCommandLane {
    private var tail: Task<Void, Never>?
    private var depth: Int = 0

    var isBusy: Bool { depth > 0 }

    func enqueue<T: Sendable>(
        _ operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        depth += 1
        let previous = tail
        let job = Task<T, Error> {
            if let previous { await previous.value }
            return try await operation()
        }
        tail = Task { _ = await job.result }
        defer { depth = max(0, depth - 1) }
        return try await job.value
    }
}
