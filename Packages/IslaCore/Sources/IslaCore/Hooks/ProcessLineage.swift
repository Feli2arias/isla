import Darwin

/// Parent chain of a process, read with `proc_pidinfo`. The hook helper records it right away,
/// because the shell between the agent and the helper is usually gone by the time Isla looks.
public enum ProcessLineage {
    public static func parent(of pid: Int32) -> Int32? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size else { return nil }
        return Int32(info.pbsi_ppid)
    }

    /// `pid` first, then its parents, nearest first; stops at launchd.
    public static func chain(from pid: Int32, limit: Int = 12) -> [Int32] {
        var result: [Int32] = []
        var current = pid
        while current > 1, result.count < limit, !result.contains(current) {
            result.append(current)
            guard let next = parent(of: current) else { break }
            current = next
        }
        return result
    }

    /// The controlling terminal of a process, e.g. "/dev/ttys012".
    public static func tty(of pid: Int32) -> String? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        let device = dev_t(bitPattern: info.e_tdev)
        guard device != dev_t(bitPattern: UInt32.max), device != 0, let name = devname(device, S_IFCHR) else { return nil }
        let text = String(cString: name)
        return text.isEmpty || text == "??" ? nil : "/dev/" + text
    }

    /// The first terminal found walking up from `pid` (hooks themselves run without one).
    public static func firstTTY(in chain: [Int32]) -> String? {
        chain.lazy.compactMap(tty).first
    }

    /// A process's environment (same user only), read from KERN_PROCARGS2 after argv.
    public static func environment(of pid: Int32, keys: Set<String>) -> [String: String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [:] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [:] }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 }
        while index < size, buffer[index] == 0 { index += 1 }
        var skipped = 0
        while skipped < Int(argc), index < size {
            while index < size, buffer[index] != 0 { index += 1 }
            index += 1
            skipped += 1
        }
        var result: [String: String] = [:]
        while index < size, buffer[index] != 0 {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            let entry = String(decoding: buffer[start..<index], as: UTF8.self)
            if let equals = entry.firstIndex(of: "=") {
                let key = String(entry[..<equals])
                if keys.contains(key) { result[key] = String(entry[entry.index(after: equals)...]) }
            }
            index += 1
        }
        return result
    }
}
