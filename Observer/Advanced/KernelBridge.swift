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
    /// 内核读失败后置位，避免每次扫描都重试
    private static var kernelReadBroken = true   // 内核页表读返回全零，默认禁用

    static func readProcess(pid: Int32, addr: UInt64, size: Int) -> Data? {
        if kernelReadBroken { return nil }
        guard ready, size > 0 else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        let r: Int32 = buf.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return -1 }
            return obs_proc_read(pid, addr, base, UInt64(size))
        }
        if r != 0 { kernelReadBroken = true; return nil }
        return Data(buf)
    }

    static func procBaseProbe(pid: Int32) -> UInt64 { obs_proc_base_probe(pid) }

    /// proc→task→map→pmap 链路
    static func procChain(pid: Int32) -> String {
        let p = obs_proc_chain(pid)
        return String(cString: p)
    }

    /// 自测：用内核页表遍历读自己进程里一个已知变量，不需要开游戏
    static func selfTest() -> String {
        guard obs_offsets_ready() == 1 else { return "offsets 未就绪，无法自测" }
        let expected: UInt64 = 0x1122334455667788
        var probeValue: UInt64 = expected
        return withUnsafeMutablePointer(to: &probeValue) { ptr -> String in
            let va = UInt64(UInt(bitPattern: ptr))
            var out: UInt64 = 0
            let code: Int32 = withUnsafeMutableBytes(of: &out) { raw -> Int32 in
                guard let base = raw.baseAddress else { return -1 }
                return obs_proc_read(getpid(), va, base, 8)
            }
            let got = String(out, radix: 16)
            let want = String(expected, radix: 16)
            let ok = (code == 0 && out == expected)
            return "code=\(code) got=0x\(got) want=0x\(want) \(ok ? "OK" : "FAIL")"
        }
    }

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
