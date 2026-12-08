import Foundation
import Darwin.Mach

/// 目标进程访问：attach / 读写 / 模块基址
final class RemoteProcess {

    let pid: pid_t
    private(set) var task: mach_port_t = 0
    private(set) var attached = false

    init(pid: pid_t) {
        self.pid = pid
    }

    deinit {
        if attached { mach_port_deallocate(mach_task_self_, task) }
    }

    @discardableResult
    func attach() -> Bool {
        guard !attached else { return true }
        var t: mach_port_t = 0
        let kr = task_for_pid(mach_task_self_, pid, &t)
        guard kr == KERN_SUCCESS else { return false }
        task = t
        attached = true
        return true
    }

    // MARK: - 读

    func read(_ address: UInt64, size: Int) -> Data? {
        guard attached, address != 0, size > 0, size < 64 * 1024 * 1024 else { return nil }
        var out = Data(count: size)
        var got: mach_vm_size_t = 0
        let kr = out.withUnsafeMutableBytes { buf -> kern_return_t in
            guard let base = buf.baseAddress else { return KERN_FAILURE }
            return mach_vm_read_overwrite(task, address, mach_vm_size_t(size),
                                          UInt64(UInt(bitPattern: base)), &got)
        }
        guard kr == KERN_SUCCESS, got == mach_vm_size_t(size) else { return nil }
        return out
    }

    func read<T>(_ address: UInt64, as: T.Type = T.self) -> T? {
        guard let data = read(address, size: MemoryLayout<T>.size) else { return nil }
        return data.withUnsafeBytes { $0.load(as: T.self) }
    }

    func readCString(_ address: UInt64, max: Int = 64) -> String? {
        guard let data = read(address, size: max) else { return nil }
        let bytes = [UInt8](data).prefix { $0 != 0 }
        return String(bytes: bytes, encoding: .utf8)
    }

    // MARK: - 写

    @discardableResult
    func write(_ address: UInt64, data: Data) -> Bool {
        guard attached, address != 0, !data.isEmpty else { return false }
        let kr = data.withUnsafeBytes { buf -> kern_return_t in
            guard let base = buf.baseAddress else { return KERN_FAILURE }
            return mach_vm_write(task, address,
                                 vm_offset_t(UInt(bitPattern: base)),
                                 mach_msg_type_number_t(data.count))
        }
        return kr == KERN_SUCCESS
    }

    @discardableResult
    func write<T>(_ address: UInt64, _ value: T) -> Bool {
        var v = value
        return withUnsafeBytes(of: &v) { write(address, data: Data($0)) }
    }

    /// 保护改为可读写（改视角/参数时用）
    @discardableResult
    func makeWritable(_ address: UInt64, size: Int) -> Bool {
        guard attached else { return false }
        return mach_vm_protect(task,
                               mach_vm_address_t(address),
                               mach_vm_size_t(size),
                               boolean_t(0),
                               vm_prot_t(VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) == KERN_SUCCESS
    }

    // MARK: - 模块基址

    /// 通过 dyld_all_image_infos 取目标进程已加载镜像
    func images() -> [(path: String, base: UInt64)] {
        var result: [(String, UInt64)] = []

        // task_dyld_info: [0] all_image_info_addr 低 32 位 [1] 高 32 位
        var buf = [UInt32](repeating: 0, count: 8)
        var count = mach_msg_type_number_t(buf.count)
        let kr = buf.withUnsafeMutableBufferPointer { bp -> kern_return_t in
            guard let base = bp.baseAddress else { return KERN_FAILURE }
            return base.withMemoryRebound(to: integer_t.self, capacity: buf.count) {
                task_info(task, task_flavor_t(TASK_DYLD_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return [] }

        let infoAddr = UInt64(buf[0]) | (UInt64(buf[1]) << 32)
        guard infoAddr != 0 else { return [] }

        // struct dyld_all_image_infos：+4 infoArrayCount，+8 infoArray
        guard let all = read(infoAddr, size: 40) else { return [] }
        let n = Int(all.uint32(at: 4))
        guard n > 0, n < 4096 else { return [] }
        // dyld_image_info: { const char *path; uintptr_t loadAddress; uintptr_t modDate; }
        guard let table = read(all.uint64(at: 8), size: n * 24) else { return [] }
        table.withUnsafeBytes { p in
            for i in 0..<n {
                let pathPtr = p.load(fromByteOffset: i * 24, as: UInt64.self)
                let base = p.load(fromByteOffset: i * 24 + 8, as: UInt64.self)
                if let path = readCString(pathPtr, max: 512) {
                    result.append((path, base))
                }
            }
        }
        return result
    }

    func moduleBase(name: String) -> UInt64? {
        images().first { $0.path.contains(name) }?.base
    }
}


