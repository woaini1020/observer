import Foundation
import Darwin.Mach

// iOS SDK 鏈鍑?mach_vm_region锛岀敤 silgen 缁戝畾
@_silgen_name("mach_vm_region")
private func obr_vm_region(_ targetTask: mach_port_t,
                           _ address: UnsafeMutablePointer<mach_vm_address_t>,
                           _ size: UnsafeMutablePointer<mach_vm_size_t>,
                           _ flavor: vm_region_flavor_t,
                           _ info: UnsafeMutablePointer<Int32>,
                           _ infoCnt: UnsafeMutablePointer<mach_msg_type_number_t>,
                           _ objectName: UnsafeMutablePointer<mach_port_t>) -> kern_return_t

/// 鍋忕Щ鎵弿鍣細鍦ㄧ洰鏍囪繘绋嬪唴瀛橀噷鎵壒寰佺爜锛岃嚜鍔ㄥ畾浣?GNames / GObjects / GWorld
///
/// 鎬濊矾锛堜笉渚濊禆浠讳綍鐗堟湰鍙凤級锛?
///   1. GNames锛欶NamePool 绗?0 涓?entry 姘歌繙鏄?"None" 鈫?鍖归厤 `00 01 'None' 00`
///      鈫?鍐嶅湪鍐呭瓨閲屾壘"鎸囧悜瀹冪殑閭ｄ釜鎸囬拡"锛岄偅涓寚閽堟墍鍦ㄧ殑鍏ㄥ眬灏辨槸 GNames
///   2. GObjects锛氭壘婊¤冻銆孨um/Max 鍚堢悊 + 琛ㄩ」鎸囧悜鐨?UObject 绫诲悕鍙В鏋愩€嶇殑鍏ㄥ眬
///   3. GWorld锛氱敤 GObjects 鍒楀嚭鍏ㄩ儴 UObject锛屾寫绫诲悕 == "World" 鐨勫疄渚嬶紝
///      鍐嶆壘鎸佹湁瀹冪殑鍏ㄥ眬鎸囬拡
final class OffsetScanner {

    enum Phase: String {
        case idle = "寰呮満"
        case names = "瀹氫綅 GNames"
        case objects = "瀹氫綅 GObjects"
        case world = "瀹氫綅 GWorld"
        case done = "瀹屾垚"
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

    /// 鍗曟鎵弿鏈€澶氳澶氬皯瀛楄妭锛岄槻姝㈡壂鍒板嚑涓?G 鍗℃
    var maxScanBytes: Int = 2048 * 1024 * 1024
    private(set) var dbgReadFail = 0
    private(set) var dbgChunks = 0
    private(set) var dbgBytes = 0
    private(set) var dbgRegionsScanned = 0
    private var scanned: Int = 0

    init(proc: RemoteProcess) {
        self.proc = proc
    }

    func cancel() { cancelled = true }

    // MARK: - 瀵瑰鍏ュ彛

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
                        note: "\"None\" entry @0x\(String(namesHint.entry, radix: 16)) 路 \(namesHint.kind)"))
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

    /// 杩涚▼澶栬鍙栬瘖鏂細鍒ゆ柇 task 绔彛鏄惁鐪熺殑鍙敤
    func diagnose(_ proc: RemoteProcess) -> [String] {
        var out: [String] = []
        guard proc.attached else { return ["鏈?attach"] }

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
                out.append("mach_vm_read FAIL (kernel refused)")
            }
        } else {
            out.append("mach_vm_region FAIL kr=\(kr3)")
        }
        return out
    }

    /// 蹇€熸帰娴嬶細鍐呭瓨閲屾湁娌℃湁 UE 鍚嶅瓧姹犵壒寰侊紙鍒ゆ柇寮曟搸绫诲瀷锛?
    func probeSignals(limitBytes: Int = 48 << 20) -> String {
        let saved = maxScanBytes
        maxScanBytes = limitBytes

        scanned = 0
        let ansi = countMatches(pattern: OffsetScanner.pattern("4E 6F 6E 65"), cap: 50)
        scanned = 0
        let wide = countMatches(pattern: OffsetScanner.pattern("4E 00 6F 00 6E 00 65 00"), cap: 50)
        scanned = 0
        let obj = countMatches(pattern: OffsetScanner.pattern("4F 62 6A 65 63 74"), cap: 50)
        scanned = 0
        let http = countMatches(pattern: OffsetScanner.pattern("68 74 74 70"), cap: 50)
        scanned = 0
        let tencent = countMatches(pattern: OffsetScanner.pattern("63 6F 6D 2E 74 65 6E 63 65 6E 74"), cap: 50)

        maxScanBytes = saved
        return "None=\(ansi) Wide=\(wide) Obj=\(obj) http=\(http) tencent=\(tencent)"
    }

    /// 鍛戒腑璁℃暟锛堝懡涓暟杈惧埌 cap 灏卞仠锛?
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

    /// "None" 鐨勪袱绉嶇紪鐮侊細
    ///   ANSI : header(0x0100 = len4<<6) + "None" + 0
    ///   UTF16: header(0x0101 = len4<<6|1) + N\0o\0n\0e\0
    private func findGNamesEntry() -> NamesHint? {
        let ansi = OffsetScanner.pattern("00 01 4E 6F 6E 65 00")
        let wide = OffsetScanner.pattern("01 01 4E 00 6F 00 6E 00 65 00")

        for (pat, kind) in [(ansi, "ANSI"), (wide, "UTF16")] {
            var found: UInt64 = 0
            scanMemory(pattern: pat) { addr -> Bool in
                // 鍥炶纭锛歨eader 浣庝綅鏄暱搴︼紝瀛楃涓茬‘瀹炴槸 None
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
            // 超过 512MB 的稀疏保留区会瞬间吃掉扫描配额，跳过
            if region.size > (512 << 20) { continue }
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
                                    // 甯冨眬闇€瑕佽褰曚笅鏉ョ粰 UEGame 鐢?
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

    /// 鏍￠獙鍊欓€夊叏灞€鍍忎笉鍍?TUObjectArray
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
                   note: "num=\(num) 路 绫诲悕鏍锋湰 \(samples.joined(separator: "/"))")
    }

    // MARK: - GWorld

    private func findGWorld() -> Hit? {
        guard DFM.gObjects != 0, DFM.gNames != 0 else { return nil }

        let game = UEGame(proc: proc)
        let objects = game.objectAddresses()
        guard !objects.isEmpty else { return nil }

        // 鎵剧被鍚?== World 鐨?UObject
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
                // 杩涗竴姝ョ‘璁わ細UWorld + PersistentLevel 鏈夋晥銆丄ctors 鏁扮粍鍚堢悊
                if let level = proc.read(world + DFM.worldPersistentLevel, size: 8)?.uint64(at: 0), level != 0,
                   let arr = proc.read(level + DFM.levelActors, size: 16) {
                    let (ptr, count) = UERead.tarray(arr, at: 0)
                    if ptr != 0, count > 0, count < 200_000 {
                        return Hit(phase: .world, address: storage.address, confidence: 92,
                                   note: "UWorld @0x\(String(world, radix: 16)) 路 Actors=\(count)")
                    }
                }
                return Hit(phase: .world, address: storage.address, confidence: 70,
                           note: "UWorld @0x\(String(world, radix: 16))锛圓ctors 鏈獙璇侊級")
            }
        }
        return nil
    }

    // MARK: - 鍩虹宸ュ叿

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

    /// 鍖哄煙鏋氫妇缁熻锛堣瘖鏂敤锛?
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

    /// 鍦ㄦ墍鏈夊彲鍐欏唴瀛橀噷鎵俱€屽€肩瓑浜?target 鐨?8 瀛楄妭鎸囬拡銆嶏紝杩斿洖瀹冩墍鍦ㄧ殑鍦板潃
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

    /// 閫氶厤绗︾壒寰佺爜鎵弿锛?? 琛ㄧず浠绘剰瀛楄妭锛?
    private func scanMemory(pattern: [UInt8?], onFound: (UInt64) -> Bool) {
        let sig = pattern.map { $0 ?? 0 }
        let mask = pattern.map { $0 != nil }
        let n = sig.count
        guard n > 0 else { return }

        for region in writableRegions() {
            if cancelled { break }
            // 超过 512MB 的稀疏保留区会瞬间吃掉扫描配额，跳过
            if region.size > (512 << 20) { continue }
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

                // 绗竴涓?chunk 鍏?0 瑙嗕綔闆堕〉鍖猴紙vm_allocate 鍑烘潵鐨勶級锛屾暣鍧楄烦杩?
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

    /// FName 瑙ｆ瀽锛堜笌 UEGame 鍚岀畻娉曪紝渚涙牎楠岀敤锛?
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

    // MARK: - 鎸佷箙鍖?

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



