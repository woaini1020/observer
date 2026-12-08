import Foundation

/// kfund / libkfd 内核读写封装
enum KernelBridge {

    static func initialize() -> String {
        guard let p = obs_kernel_init() else { return "初始化返回空" }
        return String(cString: p)
    }

    static var ready: Bool { obs_kernel_ready() == 1 }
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
