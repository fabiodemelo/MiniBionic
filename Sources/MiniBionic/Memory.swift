import AppKit
import Darwin
import MiniBionicCore

/// Live memory figures, the same "Memory" number Activity Monitor shows
/// (physical footprint, which includes the GPU memory models are loaded into).
struct MemorySnapshot: Equatable {
    var bionicBytes: UInt64 = 0
    var macUsedBytes: UInt64 = 0
    var macTotalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    var ownBytes: UInt64 = 0

    var macUsedFraction: Double {
        macTotalBytes == 0 ? 0 : Double(macUsedBytes) / Double(macTotalBytes)
    }
}

enum MemoryProbe {
    static func snapshot() -> MemorySnapshot {
        let roots = NSRunningApplication.runningApplications(withBundleIdentifier: "ai.elementlabs.bionic")
            .map(\.processIdentifier)
        let pids = roots.isEmpty ? [] : ProcessTree.descendants(of: roots, in: processTable())
        return MemorySnapshot(
            bionicBytes: pids.reduce(0) { $0 + footprint($1) },
            macUsedBytes: macUsed(),
            ownBytes: footprint(getpid()))
    }

    static func footprint(_ pid: Int32) -> UInt64 {
        var info = rusage_info_v4()
        let status = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return status == 0 ? info.ri_phys_footprint : 0
    }

    /// Every process's id and parent id, from the kernel.
    private static func processTable() -> [(pid: Int32, ppid: Int32)] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let count = size / MemoryLayout<kinfo_proc>.stride
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: count + 16)
        size = procs.count * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [] }
        return procs.prefix(size / MemoryLayout<kinfo_proc>.stride)
            .map { (pid: $0.kp_proc.p_pid, ppid: $0.kp_eproc.e_ppid) }
    }

    /// Memory in use the way Activity Monitor counts it: app + wired + compressed.
    private static func macUsed() -> UInt64 {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        let page = UInt64(getpagesize())
        let app = UInt64(stats.internal_page_count) - UInt64(stats.purgeable_count)
        return (app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)) * page
    }
}
