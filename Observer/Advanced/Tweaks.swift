import Foundation

/// 数值调整：开镜速度 / 射速（对应原包 `_开镜速度` `_开火速度`）
final class Tweaks {

    private let proc: RemoteProcess
    private var original: [UInt64: Float] = [:]

    var enabled = false
    /// 0.2 = 快 5 倍，1.0 = 原值，3.0 = 慢
    var adsScale: Double = 1.0
    var fireScale: Double = 1.0

    init(proc: RemoteProcess) {
        self.proc = proc
    }

    /// pawn 变化时调用（换角色/复活都会变）
    func apply(pawn: UInt64) {
        guard enabled, pawn != 0 else { return }

        write(pawn + DFM.pawnADSMultiplier, value: adsScale)
        write(pawn + DFM.pawnFireRateScale, value: fireScale)
    }

    func restore() {
        for (addr, value) in original {
            var v = value
            _ = proc.write(addr, data: Data(bytes: &v, count: 4))
        }
        original.removeAll()
    }

    // MARK: - 私有

    private func write(_ addr: UInt64, value: Double) {
        guard value > 0 else { return }
        let clamped = max(0.2, min(5.0, value))
        // 首次写入前备份原值，退出时还原
        if original[addr] == nil, let cur = proc.read(addr, size: 4) {
            original[addr] = cur.float(at: 0)
        }
        var f = Float(clamped)
        _ = proc.write(addr, data: Data(bytes: &f, count: 4))
    }
}
