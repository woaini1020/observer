import Foundation
import Darwin
import Darwin.Mach

// iOS SDK 没有导出这两个 Mach 符号，用 silgen 直接绑定
@_silgen_name("mach_vm_read_overwrite")
private func obr_vm_read_overwrite(_ targetTask: mach_port_t,
                                   _ address: mach_vm_address_t,
                                   _ size: mach_vm_size_t,
                                   _ data: mach_vm_address_t,
                                   _ outsize: UnsafeMutablePointer<mach_vm_size_t>) -> kern_return_t

@_silgen_name("mach_vm_write")
private func obr_vm_write(_ targetTask: mach_port_t,
                          _ address: mach_vm_address_t,
                          _ data: vm_offset_t,
                          _ dataCnt: mach_msg_type_number_t) -> kern_return_t

/// 目标进程访问：attach / 读写 / 模块基址
final class RemoteProcess {

    let pid: pid_t
    private(set) var task: mach_port_t = 0
    private(set) var attached = false
    /// images() 的中间结果，供诊断
    var lastImageDebug = ""
    /// 读游戏 Mach-O 头验证读取是否真实
    func machHeaderProbe() -> String {
        var buf = [UInt32](repeating: 0, count: 8)
        var count = mach_msg_type_number_t(buf.count)
        let kr: kern_return_t = buf.withUnsafeMutableBufferPointer { bp -> kern_return_t in
            guard let base = bp.baseAddress else { return KERN_FAILURE }
            return base.withMemoryRebound(to: integer_t.self, capacity: bp.count) {
                task_info(task, task_flavor_t(TASK_DYLD_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return "TASK_DYLD_INFO FAIL kr=\(kr)" }
        let infoAddr = UInt64(buf[0]) | (UInt64(buf[1]) << 32)
        guard infoAddr != 0, let all = read(infoAddr, size: 24) else { return "读 dyld info 失败 @0x\(String(infoAddr, radix: 16))" }
        let n = all.uint32(at: 4)
        let arrayPtr = all.uint64(at: 8)
        guard n > 0, n < 4096, let table = read(arrayPtr, size: 24) else { return "info=0x\(String(infoAddr, radix: 16)) n=\(n) array=0x\(String(arrayPtr, radix: 16)) 读表失败" }
        let firstAddr = table.uint64(at: 8)
        guard let head = read(firstAddr, size: 16) else { return "n=\(n) 首镜像=0x\(String(firstAddr, radix: 16)) 读头失败" }
        let magic = head.uint32(at: 0)
        return "n=\(n) 首镜像=0x\(String(firstAddr, radix: 16)) magic=0x\(String(magic, radix: 16)) \(magic == 0xFEEDFACF || magic == 0xCFFAEDFE ? "✅ 读出真实内存" : "❌ 读到的是空/错误数据")"
    }

    private var ownsTaskPort = false

    init(pid: pid_t) {
        self.pid = pid
    }

    deinit {
        if attached, ownsTaskPort { mach_port_deallocate(mach_task_self_, task) }
    }

    @discardableResult
    func attach() -> Bool {
        guard !attached else { return true }
        var t: mach_port_t = 0
        let kr = task_for_pid(mach_task_self_, pid, &t)
        guard kr == KERN_SUCCESS else { return false }
        task = t
        attached = true
        ownsTaskPort = true
        return true
    }

    /// 注入到游戏进程时用：直接拿自己的 task 端口，不需要 task_for_pid
    @discardableResult
    func attachSelf() -> Bool {
        task = mach_task_self_
        attached = true
        ownsTaskPort = false
        return true
    }

    // MARK: - 读

    func read(_ address: UInt64, size: Int) -> Data? {
        guard address != 0, size > 0, size <= (64 << 20) else { return nil }
        // 内核读写已就绪时优先走内核通道（task_for_pid 读不到的游戏也能读）
        if KernelBridge.procReadReady, let kd = KernelBridge.readProcess(pid: pid, addr: address, size: size) {
            return kd
        }
        guard attached else { return nil }
        var buf = [UInt8](repeating: 0, count: size)
        var got: mach_vm_size_t = 0

        let kr: kern_return_t = buf.withUnsafeMutableBufferPointer { bp -> kern_return_t in
            guard let base = bp.baseAddress else { return KERN_FAILURE }
            let dst = mach_vm_address_t(UInt(bitPattern: base))
            return obr_vm_read_overwrite(task, mach_vm_address_t(address),
                                          mach_vm_size_t(size), dst, &got)
        }
        guard kr == KERN_SUCCESS, Int(got) == size else { return nil }
        return Data(buf)
    }

    func read<T>(_ address: UInt64, as: T.Type = T.self) -> T? {
        guard let data = read(address, size: MemoryLayout<T>.size) else { return nil }
        var value: T?
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            if let base = raw.baseAddress { value = base.load(as: T.self) }
        }
        return value
    }

    func readCString(_ address: UInt64, max: Int = 64) -> String? {
        guard let data = read(address, size: max) else { return nil }
        var bytes: [UInt8] = []
        for b in data {
            if b == 0 { break }
            bytes.append(b)
        }
        return String(bytes: bytes, encoding: .utf8)
    }

    // MARK: - 写

    @discardableResult
    func write(_ address: UInt64, data: Data) -> Bool {
        guard attached, address != 0, !data.isEmpty else { return false }
        var buf = [UInt8](data)

        let kr: kern_return_t = buf.withUnsafeMutableBufferPointer { bp -> kern_return_t in
            guard let base = bp.baseAddress else { return KERN_FAILURE }
            return obr_vm_write(task, mach_vm_address_t(address),
                                 vm_offset_t(UInt(bitPattern: base)),
                                 mach_msg_type_number_t(bp.count))
        }
        return kr == KERN_SUCCESS
    }

    @discardableResult
    func write<T>(_ address: UInt64, _ value: T) -> Bool {
        var v = value
        let raw = withUnsafeBytes(of: &v) { Data($0) }
        return write(address, data: raw)
    }

    // MARK: - 模块基址

    /// 通过 dyld_all_image_infos 取目标进程已加载镜像
    func images() -> [(path: String, base: UInt64)] {
        var result: [(String, UInt64)] = []

        // task_dyld_info: [0][1] = all_image_info_addr (低/高 32 位)
        var buf = [UInt32](repeating: 0, count: 8)
        var count = mach_msg_type_number_t(buf.count)
        let kr: kern_return_t = buf.withUnsafeMutableBufferPointer { bp -> kern_return_t in
            guard let base = bp.baseAddress else { return KERN_FAILURE }
            return base.withMemoryRebound(to: integer_t.self, capacity: bp.count) {
                task_info(task, task_flavor_t(TASK_DYLD_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return [] }

        let infoAddr = UInt64(buf[0]) | (UInt64(buf[1]) << 32)
        guard infoAddr != 0 else { return [] }

        // dyld_all_image_infos: +4 infoArrayCount, +8 infoArray
        guard let all = read(infoAddr, size: 40) else { return [] }
        let n = Int(all.uint32(at: 4))
        guard n > 0, n < 4096 else { return [] }
        guard let table = read(all.uint64(at: 8), size: n * 24) else { return [] }

        for i in 0..<n {
            let pathPtr = table.uint64(at: i * 24)
            let base = table.uint64(at: i * 24 + 8)
            if let p = readCString(pathPtr, max: 512) {
                result.append((p, base))
            }
        }
        return result
    }

    func moduleBase(name: String) -> UInt64? {
        images().first { $0.path.contains(name) }?.base
    }
}


