import Foundation
import CoreGraphics

/// UE 对象系统访问：GObjects 遍历 + FName 解析
final class UEGame {

    let proc: RemoteProcess
    private var nameCache: [Int32: String] = [:]

    init(proc: RemoteProcess) {
        self.proc = proc
    }

    // MARK: - GObjects

    /// TUObjectArray（布局由 DFM.gobjects* 决定，扫描器会校准）
    func objectAddresses() -> [UInt64] {
        guard let header = proc.read(DFM.gObjects, size: 0x30) else { return [] }
        let num = Int(header.int32(at: Int(DFM.gobjectsNumOffset)))
        guard num > 0, num < 2_000_000 else { return [] }

        let tablePtr = header.uint64(at: Int(DFM.gobjectsArrayOffset))
        guard tablePtr != 0 else { return [] }
        guard let table = proc.read(tablePtr, size: num * 8) else { return [] }

        var out: [UInt64] = []
        out.reserveCapacity(num)
        for i in 0..<num {
            let item = table.uint64(at: i * 8)
            guard item != 0 else { continue }
            guard let obj = proc.read(item, size: 8)?.uint64(at: 0) else { continue }
            if obj != 0 { out.append(obj) }
        }
        return out
    }

    // MARK: - 类名

    func className(of obj: UInt64) -> String? {
        guard let cls = proc.read(obj + DFM.uobjectClass, size: 8)?.uint64(at: 0), cls != 0 else { return nil }
        return nameObject(of: cls)
    }

    /// obj 自身的 FName
    func nameObject(of obj: UInt64) -> String? {
        guard let idxRaw = proc.read(obj + DFM.uobjectNameID, size: 4)?.int32(at: 0) else { return nil }
        if let cached = nameCache[idxRaw] { return cached }
        guard let name = resolveName(index: idxRaw) else { return nil }
        nameCache[idxRaw] = name
        return name
    }

    /// FNamePool（UE4.23+）
    ///   每个 block 0x4000 个 entry，指针存于 pool 头部
    private func resolveName(index rawIndex: Int32) -> String? {
        let index = rawIndex
        let isWide = (index & 1) != 0
        let idx = Int(index >> 1)
        let block = idx / 0x4000
        let offset = idx % 0x4000

        guard block >= 0, block < 8192 else { return nil }
        guard let blockPtr = proc.read(DFM.gNames + UInt64(block) * 8, size: 8)?.uint64(at: 0),
              blockPtr != 0 else { return nil }

        let entry = blockPtr + UInt64(offset * 2)
        guard let header = proc.read(entry, size: 2)?.uint16(at: 0) else { return nil }
        let len = Int(header >> 6)
        guard len > 0, len < 1024 else { return nil }

        if isWide {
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
            let bytes = [UInt8](data).prefix { $0 != 0 }
            return String(bytes: bytes, encoding: .utf8)
        }
    }

    // MARK: - 世界

    func world() -> UInt64? {
        guard let w = proc.read(DFM.gWorld, size: 8)?.uint64(at: 0), w != 0 else { return nil }
        return w
    }

    func actors() -> [UInt64] {
        guard let w = world() else { return [] }
        guard let level = proc.read(w + DFM.worldPersistentLevel, size: 8)?.uint64(at: 0), level != 0 else { return [] }
        guard let arr = proc.read(level + DFM.levelActors, size: 16) else { return [] }
        let (ptr, count) = UERead.tarray(arr, at: 0)
        guard ptr != 0, count > 0, count < 200_000 else { return [] }
        guard let raw = proc.read(ptr, size: count * 8) else { return [] }
        var out: [UInt64] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            let a = raw.uint64(at: i * 8)
            if a != 0 { out.append(a) }
        }
        return out
    }

    func localController() -> UInt64? {
        guard let w = world() else { return nil }
        guard let gi = proc.read(w + DFM.worldGameInstance, size: 8)?.uint64(at: 0), gi != 0 else { return nil }
        // UGameInstance::LocalPlayers → ULocalPlayer::PlayerController
        guard let players = proc.read(gi + 0x38, size: 16) else { return nil }
        let (ptr, count) = UERead.tarray(players, at: 0)
        guard ptr != 0, count > 0 else { return nil }
        guard let lp = proc.read(ptr, size: 8)?.uint64(at: 0), lp != 0 else { return nil }
        guard let pc = proc.read(lp + 0x30, size: 8)?.uint64(at: 0), pc != 0 else { return nil }
        return pc
    }

    func cameraPOV(controller: UInt64) -> POV? {
        guard let cam = proc.read(controller + DFM.controllerPlayerCameraManager, size: 8)?.uint64(at: 0),
              cam != 0 else { return nil }
        let size = DFM.doublePrecision ? 0x40 : 0x2C
        guard let data = proc.read(cam + DFM.cameraCachePOV, size: size) else { return nil }
        return UERead.pov(data, at: 0)
    }

    func actorLocation(_ actor: UInt64) -> Vec3? {
        guard let comp = proc.read(actor + DFM.actorRootComponent, size: 8)?.uint64(at: 0), comp != 0 else { return nil }
        let size = DFM.doublePrecision ? 24 : 12
        guard let data = proc.read(comp + DFM.componentRelativeLocation, size: size) else { return nil }
        return UERead.vec(data, at: 0)
    }

    func actorName(_ actor: UInt64) -> String {
        guard let ps = proc.read(actor + DFM.pawnPlayerState, size: 8)?.uint64(at: 0), ps != 0 else { return "" }
        guard let fname = proc.read(ps + DFM.playerStateName, size: 4)?.int32(at: 0) else { return "" }
        return resolveName(index: fname) ?? ""
    }
}

