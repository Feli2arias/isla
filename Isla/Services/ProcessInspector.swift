import Darwin
import Foundation

/// One running process, read with libproc (no permissions needed for our own user's processes).
struct ProcessBasics: Sendable {
    let pid: pid_t
    let parent: pid_t
    let name: String
    let startedAt: Date
}

enum ProcessInspector {
    private static let pathBufferSize = 4 * Int(MAXPATHLEN)

    private static let timebase: (numer: UInt64, denom: UInt64) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return (UInt64(info.numer), UInt64(max(info.denom, 1)))
    }()

    /// Cheap pass over every process: parent and short name only.
    static func allBasics() -> [ProcessBasics] {
        allPIDs().compactMap(basics)
    }

    static func allPIDs() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 128)
        let count = pids.withUnsafeMutableBufferPointer { buffer in
            proc_listallpids(buffer.baseAddress, Int32(buffer.count * MemoryLayout<pid_t>.size))
        }
        return pids.prefix(Int(max(count, 0))).filter { $0 > 0 }
    }

    static func basics(_ pid: pid_t) -> ProcessBasics? {
        var bsd = proc_bsdinfo()
        let bsdSize = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, bsdSize) == bsdSize else { return nil }
        let name = cString(&bsd.pbi_name).isEmpty ? cString(&bsd.pbi_comm) : cString(&bsd.pbi_name)
        return ProcessBasics(
            pid: pid,
            parent: pid_t(bsd.pbi_ppid),
            name: name,
            startedAt: Date(timeIntervalSince1970: TimeInterval(bsd.pbi_start_tvsec))
        )
    }

    /// Total CPU time used so far, in nanoseconds.
    static func cpuNanos(_ pid: pid_t) -> UInt64? {
        var task = proc_taskinfo()
        let taskSize = Int32(MemoryLayout<proc_taskinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &task, taskSize) == taskSize else { return nil }
        return (task.pti_total_user + task.pti_total_system) &* timebase.numer / timebase.denom
    }

    static func path(_ pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: pathBufferSize)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return "" }
        return String(cString: buffer)
    }

    static func workingDirectory(_ pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = cString(&info.pvi_cdir.vip_path)
        return path.isEmpty ? nil : path
    }

    /// Command-line arguments (argv) via KERN_PROCARGS2.
    static func arguments(_ pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 } // executable path
        while index < size, buffer[index] == 0 { index += 1 } // padding
        var arguments: [String] = []
        while arguments.count < Int(argc), index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            arguments.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return arguments
    }

    private static func cString<T>(_ tuple: inout T) -> String {
        withUnsafePointer(to: &tuple) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) }
        }
    }
}
