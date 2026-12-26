import Foundation

/// Limits newly copied payload; verification and reads of reusable blocks
/// are reported separately. A maximum burst of one block is permitted.
struct RateLimiter {
    private let bytesPerSecond: Double?
    private var next: ContinuousClock.Instant?

    init(mebibytes: Int?) {
        if let value = mebibytes, (1...10000).contains(value) {
            bytesPerSecond = Double(value) * 1024 * 1024
        } else {
            bytesPerSecond = nil
        }
    }

    mutating func beforeReading(bytes: Int64) async throws {
        guard let bytesPerSecond else { return }
        if let next, next > .now {
            try await Task.sleep(until: next, clock: .continuous)
        }
        next = ContinuousClock.now.advanced(by: .seconds(Double(bytes) / bytesPerSecond))
    }
}
