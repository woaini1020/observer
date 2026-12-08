import Foundation
import Darwin.Mach

// iOS SDK 未导出 mach_vm_region，用 silgen 绑定
@_silgen_name("mach_vm_region")
private func obr_vm_region(_ targetTask: mach_port_t,
                           _ address: UnsafeMutablePointer<mach_vm_address_t>,
                           _ size: UnsafeMutablePointer<mach_vm_size_t>,
                           _ flavor: vm_region_flavor_t,
                           _ info: UnsafeMutablePointer<Int32>,
                           _ infoCnt: UnsafeMutablePointer<mach_msg_type_number_t>,
                           _ objectName: UnsafeMutablePointer<mach_port_t>) -> kern_return_t

/// 偏移扫描器：在目标进程内存里扫特征码，自动定位 GNames / GObjects / GWorld
///
/// 思路（不依赖任何版本号）：
///   1. GNames：FNamePool 第 0 个 entry 永远是 "None" → 匹配 `00 01 'None' 00`
///      → 再在内存里找"指向它的那个指针"，那个指针所在的全局就是 GNames
///   2. GObjects：找满足「Num/Max 合理 + 表项指向的 UObject 类名可解析」的全局
///   3. GWorld：用 GObjects 列出全部 UObject，挑类名 == "World" 的实例，
///      再找持有它的全局指针
final class OffsetScanner {

    enum Phase: String {
        case idle = "待机"
        case names = "定位 GNames"
        case objects = "定位 GObjects"
        case world = "定位 GWorld"
        case done = "完成"
    }

    struct Hit {
        let phase: Phase
        let address: UInt64
        let confidence: Int      // 0-100
        let note: String
    }

    private let proc: RemoteProcess
    private(set) var cancelled = false
    private(set) var phase: Phase = .idle
    var progress: ((Double, Phase) -> Void)?

    /// 单次扫描最多读多少字节，防止扫到几个 G 卡死
    var maxScanBytes: Int = 2048 * 1024 * 1024
    // 诊断计数器
    private(set) var dbgReadFail = 0
    private(set) var dbgChunks = 0
    private(set) var dbgBytes = 0
    private(set) var dbgRegionsScanned = 0
    private var scanned: Int = 0

    init(proc: RemoteProcess) {
        self.proc = proc
    }

    func cancel() { cancelled = true }

    // MARK: - 对外入口

    func scanAll() -> [Hit] {
        cancelled = false
        scanned = 0
        var hits: [Hit] = []

        phase = .names
        progress?(0.05, phase)
        guard let namesHint = findGNamesEntry() else {
            phase = .done
            return hits
        }
        guard let gnames = findPointerStorage(of: namesHint.entry, limit: 400) else {
            phase = .done
            return hits
        }
        hits.append(Hit(phase: .names, address: gnames.address, confidence: 90,
                        note: "\"None\" entry @0x\(String(namesHint.entry, radix: 16)) · \(namesHint.kind)"))
        DFM.gNames = gnames.address

        phase = .objects
        progress?(0.45, phase)
        if let obj = findGObjects() {
            hits.append(obj)
            DFM.gObjects = obj.address
        }

        phase = .world
        progress?(0.8, phase)
        if let world = findGWorld() {
            hits.append(world)
            DFM.gWorld = world.address
        }

        phase = .done
        progress?(1.0, phase)
        return hits
    }

    /// 进程外读取诊断：判断 task 端口是否真的可用
    func diagnose(_ proc: RemoteProcess) -> [String] {
        var out: [String] = []
        guard proc.attached else { return ["未 attach"] }

        var bi = task_basic_info_data_t()
        var bc = mach_msg_type_number_t(MemoryLayout<task_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr1: kern_return_t = withUnsafeMutablePointer(to: &bi) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(bc)) {
                task_info(proc.task, task_flavor_t(TASK_BASIC_INFO), $0, &bc)
            }
        }
        out.append("TASK_BASIC_INFO " + (kr1 == KERN_SUCCESS ? "OK resident=\(bi.resident_size)" : "FAIL kr=\(kr1)"))

        var dyld = [UInt32](repeating: 0, count: 8)
        var dc = mach_msg_type_number_t(dyld.count)
        let kr2: kern_return_t = dyld.withUnsafeMutableBufferPointer { bp -> kern_return_t in
            guard let base = bp.baseAddress else { return KERN_FAILURE }
            return base.withMemoryRebound(to: integer_t.self, capacity: bp.count) {
                task_info(proc.task, task_flavor_t(TASK_DYLD_INFO), $0, &dc)
            }
        }
        let dyldAddr = UInt64(dyld[0]) | (UInt64(dyld[1]) << 32)
        out.append("TASK_DYLD_INFO " + (kr2 == KERN_SUCCESS ? "OK info=0x\(String(dyldAddr, radix: 16))" : "FAIL kr=\(kr2)"))

        var addr: mach_vm_address_t = 0x100000000
        var size: mach_vm_size_t = 0
        var obj: mach_port_t = 0
        var rc = mach_msg_type_number_t(MemoryLayout<vm_region_basic_info_data_64_t>.size / MemoryLayout<Int32>.size)
        var rinfo = vm_region_basic_info_data_64_t()
        let kr3: kern_return_t = withUnsafeMutablePointer(to: &rinfo) { ip in
            ip.withMemoryRebound(to: Int32.self, capacity: Int(rc)) {
                obr_vm_region(proc.task, &addr, &size, VM_REGION_BASIC_INFO_64, $0, &rc, &obj)
            }
        }
        if kr3 == KERN_SUCCESS {
            out.append("mach_vm_region OK base=0x\(String(addr, radix: 16)) size=\(size)")
            if let d = proc.read(addr, size: 16) {
                out.append("mach_vm_read OK \(d.count)B")
            } else {
                out.append("mach_vm_read FAIL（端口在但读不出 → 内核拒绝）")
            }
        } else {
            out.append("mach_vm_region FAIL kr=\(kr3)")
        }
        return out
    }

    /// 快速探测：内存里有没有 UE 名字池特征（判断引擎类型）
    func probeSignals(limitBytes: Int = 48 << 20) -> String {
        let saved = maxScanBytes
        maxScanBytes = limitBytes

        scanned = 0
        let ansi = countMatches(pattern: OffsetScanner.pattern("4E 6F 6E 65"), cap: 50)
        scanned = 0
        let wide = countMatches(pattern: OffsetScanner.pattern("4E 00 6F 00 6E 00 65 00"), cap: 50)
        scanned = 0
        let obj = countMatches(pattern: OffsetScanner.pattern("4F 62 6A 65 63 74"), cap: 50)

        maxScanBytes = saved
        return "None(ANSI)=\(ansi) None(UTF16)=\(wide) Object=\(obj)"
    }

    /// 命中计数（命中数达到 cap 就停）
    private func countMatches(pattern: [UInt8?], cap: Int) -> Int {
        var total = 0
        scanMemory(pattern: pattern) { _ -> Bool in
            total += 1
            return total >= cap
        }
        return total
    }

    // MARK: - GNames

    private struct NamesHint {
        let entry: UInt64
        let kind: String
    }

    /// "None" 的两种编码：
    ///   ANSI : header(0x0100 = len4<<6) + "None" + 0
    ///   UTF16: header(0x0101 = len4<<6|1) + N\0o\0n\0e\0
    private func findGNamesEntry() -> NamesHint? {
        let ansi = OffsetScanner.pattern("00 01 4E 6F 6E 65 00")
        let wide = OffsetScanner.pattern("01 01 4E 00 6F 00 6E 00 65 00")

        for (pat, kind) in [(ansi, "ANSI"), (wide, "UTF16")] {
            var found: UInt64 = 0
            scanMemory(pattern: pat) { addr -> Bool in
                // 回读确认：header 低位是长度，字符串确实是 None
                if let hdr = self.proc.read(addr, size: 2)?.uint16(at: 0) {
                    let len = Int(hdr >> 6)
                    if len == 4 { found = addr; return true }
                }
                return false
            }
            if found != 0 {
                return NamesHint(entry: found, kind: kind)
            }
            if cancelled { break }
        }
        return nil
    }

    // MARK: - GObjects

    private func findGObjects() -> Hit? {
        guard DFM.gNames != 0 else { return nil }
        let numOff = Int(DFM.gobjectsNumOffset)
        let maxOff = Int(DFM.gobjectsMaxOffset)
        let arrOff = Int(DFM.gobjectsArrayOffset)

        var best: Hit?
        var bestScore = 0

        for region in writableRegions() {
            if cancelled { break }
            var offset: UInt64 = 0
            while offset < region.size {
                if cancelled { break }
                let chunkSize = min(1 << 20, Int(region.size - offset))
                guard let chunk = proc.read(region.start + offset, size: chunkSize) else {
                    dbgReadFail += 1
                    if offset == 0 { dbgRegionsScanned += 1 }
                    break
                }
                dbgChunks += 1
                dbgBytes += chunkSize
                let bytes = [UInt8](chunk)

                var i = 0
                while i + 0x40 < bytes.count {
                    let num = Int(OffsetScanner.int32(bytes, i + numOff))
                    if num > 1_000 && num < 3_000_000 {
                        let maxV = Int(OffsetScanner.int32(bytes, i + maxOff))
                        if maxV >= num && maxV < 6_000_000 {
                            let global = region.start + offset + UInt64(i)
                            if let hit = validateObjects(global: global, arrayOff: arrOff, numOff: numOff) {
                                if hit.confidence > bestScore {
                                    bestScore = hit.confidence
                                    best = hit
                                    // 布局需要记录下来给 UEGame 用
                                    DFM.gobjectsArrayOffset = UInt64(arrOff)
                                    DFM.gobjectsNumOffset = UInt64(numOff)
                                }
                                if bestScore >= 95 { return best }
                            }
                        }
                    }
                    i += 8
                }

                offset += UInt64(chunkSize)
                scanned += chunkSize
                if scanned > maxScanBytes { return best }
                let p = min(1.0, Double(scanned) / Double(maxScanBytes))
                progress?(0.45 + p * 0.3, .objects)
            }
        }
        return best
    }

    /// 校验候选全局像不像 TUObjectArray
    private func validateObjects(global: UInt64, arrayOff: Int, numOff: Int) -> Hit? {
        guard let header = proc.read(global, size: 0x40) else { return nil }
        let num = Int(header.int32(at: numOff))
        let tablePtr = header.uint64(at: arrayOff)
        guard num > 1_000, tablePtr != 0 else { return nil }

        guard let table = proc.read(tablePtr, size: 8 * 4) else { return nil }
        var goodClasses = 0
        var samples: [String] = []

        for k in 0..<4 {
            let item = table.uint64(at: k * 8)
            guard item != 0 else { continue }
            guard let obj = proc.read(item, size: 8)?.uint64(at: 0), obj != 0 else { continue }
            guard let cls = proc.read(obj + DFM.uobjectClass, size: 8)?.uint64(at: 0), cls != 0 else { continue }
            guard let nameID = proc.read(cls + DFM.uobjectNameID, size: 4)?.int32(at: 0) else { continue }
            if let name = resolveName(index: nameID), OffsetScanner.looksLikeUEClass(name) {
                goodClasses += 1
                samples.append(name)
            }
        }

        guard goodClasses >= 2 else { return nil }
        let conf = min(95, 55 + goodClasses * 10)
        return Hit(phase: .objects, address: global, confidence: conf,
                   note: "num=\(num) · 类名样本 \(samples.joined(separator: "/"))")
    }

    // MARK: - GWorld

    private func findGWorld() -> Hit? {
        guard DFM.gObjects != 0, DFM.gNames != 0 else { return nil }

        let game = UEGame(proc: proc)
        let objects = game.objectAddresses()
        guard !objects.isEmpty else { return nil }

        // 找类名 == World 的 UObject
        var worlds: [UInt64] = []
        for obj in objects.prefix(200_000) {
            if cancelled { break }
            guard let cls = proc.read(obj + DFM.uobjectClass, size: 8)?.uint64(at: 0), cls != 0 else { continue }
            guard let nameID = proc.read(cls + DFM.uobjectNameID, size: 4)?.int32(at: 0) else { continue }
            if resolveName(index: nameID) == "World" {
                worlds.append(obj)
                if worlds.count >= 8 { break }
            }
        }
        guard !worlds.isEmpty else { return nil }

        for world in worlds {
            if let storage = findPointerStorage(of: world, limit: 200) {
                // 进一步确认：UWorld + PersistentLevel 有效、Actors 数组合理
                if let level = proc.read(world + DFM.worldPersistentLevel, size: 8)?.uint64(at: 0), level != 0,
                   let arr = proc.read(level + DFM.levelActors, size: 16) {
                    let (ptr, count) = UERead.tarray(arr, at: 0)
                    if ptr != 0, count > 0, count < 200_000 {
                        return Hit(phase: .world, address: storage.address, confidence: 92,
                                   note: "UWorld @0x\(String(world, radix: 16)) · Actors=\(count)")
                    }
                }
                return Hit(phase: .world, address: storage.address, confidence: 70,
                           note: "UWorld @0x\(String(world, radix: 16))（Actors 未验证）")
            }
        }
        return nil
    }

    // MARK: - 基础工具

    private struct Region {
        let start: UInt64
        let size: UInt64
        let protection: Int32
    }

    private func allRegions() -> [Region] {
        var out: [Region] = []
        var address: mach_vm_address_t = 0x100000000
        while true {
            var size: mach_vm_size_t = 0
            var info = vm_region_basic_info_data_64_t()
            var count = mach_msg_type_number_t(MemoryLayout<vm_region_basic_info_data_64_t>.size / MemoryLayout<integer_t>.size)
            var object: mach_port_t = 0

            let kr = withUnsafeMutablePointer(to: &info) { ip -> kern_return_t in
                ip.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { p in
                    obr_vm_region(proc.task, &address, &size, VM_REGION_BASIC_INFO_64, p, &count, &object)
                }
            }
            if kr != KERN_SUCCESS || size == 0 { break }
            out.append(Region(start: UInt64(address), size: UInt64(size), protection: info.protection))
            address = address + size
            if out.count > 4096 { break }
        }
        return out
    }

    /// 区域枚举统计（诊断用）
    func regionStats() -> String {
        let all = allRegions()
        let wr = all.filter { ($0.protection & Int32(VM_PROT_WRITE)) != 0 && $0.size > 0x1000 }
        let totalMB = all.reduce(UInt64(0)) { $0 + $1.size } / 1_048_576
        let wrMB = wr.reduce(UInt64(0)) { $0 + $1.size } / 1_048_576
        return "regions=\(all.count) wr=\(wr.count) wrMB=\(wrMB) chunks=\(dbgChunks) bytes=\(dbgBytes/1048576)MB readFail=\(dbgReadFail)"
    }

    private func writableRegions() -> [Region] {
        allRegions().filter { ($0.protection & Int32(VM_PROT_WRITE)) != 0 && $0.size > 0x1000 }
    }

    /// 在所有可写内存里找「值等于 target 的 8 字节指针」，返回它所在的地址
    private func findPointerStorage(of target: UInt64, limit: Int) -> (address: UInt64, hits: Int)? {
        var hits = 0
        var found: UInt64 = 0
        let needle = withUnsafeBytes(of: target.littleEndian) { Array($0) }

        for region in writableRegions() {
            if cancelled || found != 0 { break }
            var offset: UInt64 = 0
            while offset < region.size {
                let chunkSize = min(1 << 20, Int(region.size - offset))
                guard let chunk = proc.read(region.start + offset, size: chunkSize) else {
                    dbgReadFail += 1
                    if offset == 0 { dbgRegionsScanned += 1 }
                    break
                }
                dbgChunks += 1
                dbgBytes += chunkSize
                let bytes = [UInt8](chunk)

                var i = 0
                while i + 8 <= bytes.count {
                    if bytes[i] == needle[0], bytes[i + 1] == needle[1],
                       bytes[i + 4] == needle[4], bytes[i + 6] == needle[6] {
                        let value = OffsetScanner.readUInt64(bytes, i)
                        if value == target {
                            hits += 1
                            if found == 0 { found = region.start + offset + UInt64(i) }
                            if hits >= limit { break }
                        }
                    }
                    i += 8
                }
                offset += UInt64(chunkSize)
                scanned += chunkSize
                if scanned > maxScanBytes { break }
            }
        }
        return found == 0 ? nil : (found, hits)
    }

    /// 通配符特征码扫描（?? 表示任意字节）
    private func scanMemory(pattern: [UInt8?], onFound: (UInt64) -> Bool) {
        let sig = pattern.map { $0 ?? 0 }
        let mask = pattern.map { $0 != nil }
        let n = sig.count
        guard n > 0 else { return }

        for region in writableRegions() {
            if cancelled { break }
            var offset: UInt64 = 0
            while offset < region.size {
                let chunkSize = min(1 << 20, Int(region.size - offset))
                guard let chunk = proc.read(region.start + offset, size: chunkSize) else {
                    dbgReadFail += 1
                    if offset == 0 { dbgRegionsScanned += 1 }
                    break
                }
                dbgChunks += 1
                dbgBytes += chunkSize
                let bytes = [UInt8](chunk)
                if bytes.count < n { break }

                // 第一个 chunk 全 0 视作零页区（vm_allocate 出来的），整块跳过
                if offset == 0 && !bytes.isEmpty {
                    var allZero = true
                    let probeLen = min(4096, bytes.count)
                    for idx in 0..<probeLen where bytes[idx] != 0 { allZero = false; break }
                    if allZero { break }
                }

                var i = 0
                while i + n <= bytes.count {
                    var ok = true
                    for k in 0..<n where mask[k] {
                        if bytes[i + k] != sig[k] { ok = false; break }
                    }
                    if ok {
                        if onFound(region.start + offset + UInt64(i)) { return }
                    }
                    i += 1
                }
                offset += UInt64(chunkSize)
                scanned += chunkSize
                if scanned > maxScanBytes { return }
            }
        }
    }

    /// FName 解析（与 UEGame 同算法，供校验用）
    private func resolveName(index rawIndex: Int32) -> String? {
        let idx = Int(rawIndex >> 1)
        let block = idx / 0x4000
        let offset = idx % 0x4000
        guard block >= 0, block < 8192 else { return nil }
        guard let blockPtr = proc.read(DFM.gNames + UInt64(block) * 8, size: 8)?.uint64(at: 0),
              blockPtr != 0 else { return nil }

        let entry = blockPtr + UInt64(offset * 2)
        guard let header = proc.read(entry, size: 2)?.uint16(at: 0) else { return nil }
        let len = Int(header >> 6)
        guard len > 0, len < 512 else { return nil }

        if header & 1 != 0 {
            guard let data = proc.read(entry + 2, size: len * 2) else { return nil }
            var s = ""
            for i in 0..<len {
                let ch = data.uint16(at: i * 2)
                if ch == 0 { break }
                if let u = UnicodeScalar(UInt32(ch)) { s.unicodeScalars.append(u) }
            }
            return s
        } else {
            guard let data = proc.read(entry + 2, size: len) else { return nil }
            return String(bytes: [UInt8](data).prefix { $0 != 0 }, encoding: .utf8)
        }
    }

    static func looksLikeUEClass(_ name: String) -> Bool {
        let known = ["Object", "Class", "Function", "World", "Package", "Struct",
                     "Actor", "Pawn", "Character", "Controller", "PlayerController",
                     "GameInstance", "Level", "Blueprint", "Texture", "Material"]
        if known.contains(name) { return true }
        return name.count > 2 && name.count < 48 && !name.contains(" ")
    }

    static func pattern(_ text: String) -> [UInt8?] {
        var out: [UInt8?] = []
        for token in text.split(separator: " ") {
            if token == "??" { out.append(nil) }
            else if let b = UInt8(token, radix: 16) { out.append(b) }
        }
        return out
    }

    static func int32(_ bytes: [UInt8], _ offset: Int) -> Int32 {
        guard offset + 4 <= bytes.count else { return 0 }
        let v = UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
              | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
        return Int32(bitPattern: v)
    }

    static func readUInt64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        guard offset + 8 <= bytes.count else { return 0 }
        var v: UInt64 = 0
        for i in (0..<8).reversed() {
            v = (v << 8) | UInt64(bytes[offset + i])
        }
        return v
    }

    // MARK: - 持久化

    private static let keyPrefix = "observer.offset."

    func apply(andSave hits: [Hit]) {
        guard !hits.isEmpty else { return }
        save()
    }

    func save() {
        let d = UserDefaults.standard
        d.set(DFM.gNames, forKey: OffsetScanner.keyPrefix + "gNames")
        d.set(DFM.gObjects, forKey: OffsetScanner.keyPrefix + "gObjects")
        d.set(DFM.gWorld, forKey: OffsetScanner.keyPrefix + "gWorld")
        d.set(DFM.gobjectsArrayOffset, forKey: OffsetScanner.keyPrefix + "arrOff")
        d.set(DFM.gobjectsNumOffset, forKey: OffsetScanner.keyPrefix + "numOff")
        d.set(DFM.gobjectsMaxOffset, forKey: OffsetScanner.keyPrefix + "maxOff")
    }

    static func loadSaved() {
        let d = UserDefaults.standard
        let g = UInt64(d.double(forKey: keyPrefix + "gNames"))
        let o = UInt64(d.double(forKey: keyPrefix + "gObjects"))
        let w = UInt64(d.double(forKey: keyPrefix + "gWorld"))
        if g != 0 { DFM.gNames = g }
        if o != 0 { DFM.gObjects = o }
        if w != 0 { DFM.gWorld = w }
        let a = UInt64(d.double(forKey: keyPrefix + "arrOff"))
        let n = UInt64(d.double(forKey: keyPrefix + "numOff"))
        let m = UInt64(d.double(forKey: keyPrefix + "maxOff"))
        if a != 0 { DFM.gobjectsArrayOffset = a }
        if n != 0 { DFM.gobjectsNumOffset = n }
        if m != 0 { DFM.gobjectsMaxOffset = m }
    }
}



