import Foundation

/// kfund / libkfd 内核读写封装
enum KernelBridge {

    static func initialize() -> String {
        let p = obs_kernel_init()
        return String(cString: p)
    }

    static var ready: Bool { obs_kernel_ready() == 1 }
    /// 物理地址转换偏移是否就绪（未就绪时禁止走页表遍历，否则会 panic）
    static var procReadReady: Bool { obs_offsets_ready() == 1 }
    static var kernelBase: UInt64 { obs_kernel_base() }

    /// 从内核虚拟地址读一块内存
    static func read(_ addr: UInt64, size: Int) -> Data? {
        guard ready, size > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        let r: Int32 = buf.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return -1 }
            return obs_kernel_read(addr, base, UInt64(size))
        }
        return r == 0 ? Data(buf) : nil
    }

    /// 读目标进程内存（走内核页表遍历，不需要 task_for_pid）
    static func readProcess(pid: Int32, addr: UInt64, size: Int) -> Data? {
        guard ready, size > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        let r: Int32 = buf.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return -1 }
            return obs_proc_read(pid, addr, base, UInt64(size))
        }
        return r == 0 ? Data(buf) : nil
    }

    static func procBaseProbe(pid: Int32) -> UInt64 { obs_proc_base_probe(pid) }

    /// 内核读取链路诊断
    static func diagnose(pid: Int32) -> String {
        let offsets = obs_offsets_ready()
        let pmap = obs_offsets_ready() == 1 ? obs_proc_pmap(pid) : 0
        let probe = obs_offsets_ready() == 1 ? obs_proc_base_probe(pid) : 0
        var buf = [UInt8](repeating: 0, count: 16)
        var code: Int32 = -99
        if offsets == 1 {
            code = buf.withUnsafeMutableBytes { raw -> Int32 in
                guard let base = raw.baseAddress else { return -1 }
                return obs_proc_read(pid, 0x100000000, base, 16)
            }
        }
        return "offsets=\(offsets) pmap=0x\(String(pmap, radix: 16)) probe=0x\(String(probe, radix: 16)) read=\(code)"
    }

    static func write(_ addr: UInt64, data: Data) -> Bool {
        guard ready, !data.isEmpty else { return false }
        var buf = [UInt8](data)
        let r: Int32 = buf.withUnsafeMutableBufferPointer { bp in
            guard let base = bp.baseAddress else { return -1 }
            return obs_kernel_write(addr, base, UInt64(bp.count))
        }
        return r == 0
    }
}
