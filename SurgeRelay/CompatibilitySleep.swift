import Foundation

enum CompatibilitySleep {
    static func seconds(_ value: TimeInterval) async throws {
        try await milliseconds(Int(value * 1_000))
    }

    static func milliseconds(_ value: Int) async throws {
        try await Task.sleep(nanoseconds: UInt64(max(0, value)) * 1_000_000)
    }
}
