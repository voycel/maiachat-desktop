import Darwin
import Foundation
import Metal

/// Real-time Apple Silicon Unified Memory Architecture (UMA) and Metal GPU snapshot.
public struct MacMemorySnapshot: Codable, Hashable, Sendable {
    public let chipName: String
    public let cpuCoreCount: Int
    public let totalMemoryBytes: UInt64
    public let activeMemoryBytes: UInt64
    public let wiredMemoryBytes: UInt64
    public let compressedMemoryBytes: UInt64
    public let availableMemoryBytes: UInt64
    public let gpuAllocatedBytes: UInt64
    public let gpuRecommendedMaxBytes: UInt64
    public let gpuName: String
    public let sampledAt: Date

    public init(
        chipName: String,
        cpuCoreCount: Int,
        totalMemoryBytes: UInt64,
        activeMemoryBytes: UInt64,
        wiredMemoryBytes: UInt64,
        compressedMemoryBytes: UInt64,
        availableMemoryBytes: UInt64,
        gpuAllocatedBytes: UInt64,
        gpuRecommendedMaxBytes: UInt64,
        gpuName: String,
        sampledAt: Date = Date()
    ) {
        self.chipName = chipName
        self.cpuCoreCount = cpuCoreCount
        self.totalMemoryBytes = totalMemoryBytes
        self.activeMemoryBytes = activeMemoryBytes
        self.wiredMemoryBytes = wiredMemoryBytes
        self.compressedMemoryBytes = compressedMemoryBytes
        self.availableMemoryBytes = availableMemoryBytes
        self.gpuAllocatedBytes = gpuAllocatedBytes
        self.gpuRecommendedMaxBytes = gpuRecommendedMaxBytes
        self.gpuName = gpuName
        self.sampledAt = sampledAt
    }

    /// Combined active + wired + compressed UMA bytes currently in use.
    public var usedMemoryBytes: UInt64 {
        let sum = activeMemoryBytes.saturatingAdd(wiredMemoryBytes).saturatingAdd(compressedMemoryBytes)
        return min(sum, totalMemoryBytes)
    }

    public var usedGB: Double { Double(usedMemoryBytes) / 1_073_741_824.0 }
    public var totalGB: Double { Double(totalMemoryBytes) / 1_073_741_824.0 }
    public var wiredGB: Double { Double(wiredMemoryBytes) / 1_073_741_824.0 }
    public var gpuAllocatedGB: Double { Double(gpuAllocatedBytes) / 1_073_741_824.0 }
    public var gpuRecommendedMaxGB: Double { Double(gpuRecommendedMaxBytes) / 1_073_741_824.0 }

    /// Used fraction in `0.0 ... 1.0`.
    public var utilizationFraction: Double {
        guard totalMemoryBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedMemoryBytes) / Double(totalMemoryBytes)))
    }

    /// Compact toolbar badge such as `"48 / 256 GB"`.
    public var compactBadgeText: String {
        String(format: "%.0f / %.0f GB", usedGB, totalGB)
    }

    /// Broadcast-friendly summary such as `"Apple M5 Ultra · 48.2 / 256 GB UMA"`.
    public var detailedSummary: String {
        String(format: "%@ · %.1f / %.0f GB UMA", chipName, usedGB, totalGB)
    }
}

/// Samples Darwin `host_statistics64` and Metal `MTLCreateSystemDefaultDevice()` directly with zero shell overhead.
public enum MacMemoryTelemetry {
    /// Captures a live UMA + Metal memory snapshot on this Mac.
    public static func sample() -> MacMemorySnapshot {
        let total = ProcessInfo.processInfo.physicalMemory
        let cores = ProcessInfo.processInfo.processorCount
        let chip = chipBrandString()

        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let hostPort = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, hostPort) }

        let kr = withUnsafeMutablePointer(to: &vmStats) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(hostPort, HOST_VM_INFO64, rebound, &count)
            }
        }

        var rawPageSize: vm_size_t = 0
        let pageSize: UInt64 = host_page_size(hostPort, &rawPageSize) == KERN_SUCCESS && rawPageSize > 0
            ? UInt64(rawPageSize)
            : UInt64(getpagesize())
        let active: UInt64
        let wired: UInt64
        let compressed: UInt64
        let available: UInt64

        if kr == KERN_SUCCESS {
            active = UInt64(vmStats.active_count) * pageSize
            wired = UInt64(vmStats.wire_count) * pageSize
            compressed = UInt64(vmStats.compressor_page_count) * pageSize
            let freeAndInactive = (UInt64(vmStats.free_count) + UInt64(vmStats.inactive_count) + UInt64(vmStats.speculative_count)) * pageSize
            available = min(total, freeAndInactive)
        } else {
            active = 0
            wired = 0
            compressed = 0
            available = total
        }

        let device = MTLCreateSystemDefaultDevice()
        let gpuAllocated = UInt64(device?.currentAllocatedSize ?? 0)
        let gpuMax = device?.recommendedMaxWorkingSetSize ?? 0
        let gpuName = device?.name ?? chip

        return MacMemorySnapshot(
            chipName: chip,
            cpuCoreCount: cores,
            totalMemoryBytes: total,
            activeMemoryBytes: active,
            wiredMemoryBytes: wired,
            compressedMemoryBytes: compressed,
            availableMemoryBytes: available,
            gpuAllocatedBytes: gpuAllocated,
            gpuRecommendedMaxBytes: gpuMax,
            gpuName: gpuName,
            sampledAt: Date()
        )
    }

    /// Reads `machdep.cpu.brand_string` (e.g. `"Apple M5 Ultra"`).
    public static func chipBrandString() -> String {
        var size: Int = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else {
            return "Apple Silicon"
        }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0) == 0 else {
            return "Apple Silicon"
        }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let name = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Apple Silicon" : name
    }

    public static func formatBytesGB(_ bytes: UInt64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_073_741_824.0)
    }
}

private extension UInt64 {
    func saturatingAdd(_ other: UInt64) -> UInt64 {
        let (result, overflow) = addingReportingOverflow(other)
        return overflow ? UInt64.max : result
    }
}
