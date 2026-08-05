import Foundation

/// Memory footprint of the current process.
///
/// Needed by BOTH sides: the keyboard extension runs under a hard per-extension cap
/// (Phase 0B gate "extension memory"), and the container app needs its own numbers while
/// capturing in the background. Uses `task_info` — `phys_footprint` is the figure iOS
/// actually judges an extension by, and it is the same number Xcode's memory gauge shows.
public struct MemoryProbe: Codable, Sendable, Equatable {
    /// Bytes iOS charges this process — the number that gets an extension jettisoned.
    public let physFootprintBytes: UInt64
    /// Bytes the OS says are still available before this process is killed.
    /// `nil` on platforms without `os_proc_available_memory` (or when it returns 0).
    public let availableBytes: UInt64?

    public var physFootprintMB: Double { Double(physFootprintBytes) / 1_048_576 }
    public var availableMB: Double? { availableBytes.map { Double($0) / 1_048_576 } }

    enum CodingKeys: String, CodingKey {
        case physFootprintBytes = "phys_footprint_bytes"
        case availableBytes = "available_bytes"
    }

    public init(physFootprintBytes: UInt64, availableBytes: UInt64?) {
        self.physFootprintBytes = physFootprintBytes
        self.availableBytes = availableBytes
    }

    public static func current() -> MemoryProbe {
        MemoryProbe(physFootprintBytes: physFootprint(), availableBytes: availableMemory())
    }

    private static func physFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.phys_footprint) : 0
    }

    private static func availableMemory() -> UInt64? {
        #if os(iOS)
        let available = os_proc_available_memory()
        return available > 0 ? UInt64(available) : nil
        #else
        return nil
        #endif
    }

    public var summary: String {
        if let availableMB {
            return String(format: "%.1f MB used, %.1f MB available", physFootprintMB, availableMB)
        }
        return String(format: "%.1f MB used", physFootprintMB)
    }
}
