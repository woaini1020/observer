import Foundation
import UIKit

/// 外挂运行时：找进程 → attach → 循环 → 回传快照
final class CheatRuntime: NSObject {

    static let shared = CheatRuntime()

    /// DFM iOS bundle id（用 OBRProcess.runningApps 可打印实际值）
    var targetBundleID = "com.tencent.tmgp.dfm"

    private(set) var pid: pid_t = -1
    private(set) var proc: RemoteProcess?
    private(set) var esp: ESPEngine?
    private(set) var aim: AimEngine?
    private(set) var tweaks: Tweaks?

    private var link: CADisplayLink?
    private var frameCounter = 0
    private let workQueue = DispatchQueue(label: "observer.cheat.work", qos: .userInitiated)

    var onTick: ((ESPSnapshot, UInt64) -> Void)?
    private(set) var running = false
    private(set) var fps: Double = 0
    private var lastTickTime: CFTimeInterval = 0

    // MARK: 面板参数（未启动也保留）
    var maxDistance: Double = 400
    var boneEnabled = false
    var infoEnabled = true

    var aimEnabled = false
    var aimOnADS = true
    var aimOnFire = true
    var fovDegrees: Double = 35
    var smooth: Double = 0.35
    var prediction = 0.0        // 0=不预判，1=完全按速度偏移

    var itemsEnabled = true
    var itemKinds: Set<ItemKind> = Set(ItemKind.allCases)

    var tweakEnabled = false
    var adsScale: Double = 1.0
    var fireScale: Double = 1.0

    // MARK: - 控制

    @discardableResult
    func start() -> String {
        if running { return "已在运行" }

        let found = OBRProcess.pid(forBundleID: targetBundleID)
        guard found > 0 else { return "未找到目标进程：\(targetBundleID)" }
        pid = found

        let p = RemoteProcess(pid: pid)
        guard p.attach() else {
            return "attach 失败（pid \(pid)）：权限不足或目标有保护"
        }
        proc = p

        let e = ESPEngine(proc: p)
        e.maxDistance = maxDistance
        e.boneEnabled = boneEnabled
        e.infoEnabled = infoEnabled
        e.itemESP.enabled = itemsEnabled
        e.itemESP.kindFilter = itemKinds
        esp = e

        let a = AimEngine(proc: p)
        a.enabled = aimEnabled
        a.aimOnADS = aimOnADS
        a.aimOnFire = aimOnFire
        a.fovDegrees = fovDegrees
        a.smooth = smooth
        a.prediction = prediction
        aim = a

        let t = Tweaks(proc: p)
        t.enabled = tweakEnabled
        t.adsScale = adsScale
        t.fireScale = fireScale
        tweaks = t

        running = true
        frameCounter = 0

        DispatchQueue.main.async {
            self.link?.invalidate()
            self.link = CADisplayLink(target: self, selector: #selector(self.step))
            self.link?.preferredFramesPerSecond = 60
            self.link?.add(to: .main, forMode: .common)
        }
        return "已连接 \(targetBundleID) · pid \(pid)"
    }

    func stop() {
        running = false
        link?.invalidate()
        link = nil
        tweaks?.restore()
        tweaks = nil
        proc = nil
        esp = nil
        aim = nil
        pid = -1
    }

    // MARK: - 循环

    @objc private func step() {
        frameCounter += 1
        guard frameCounter % 4 == 0 else { return }   // ~15Hz

        workQueue.async { [weak self] in
            guard let self = self, let esp = self.esp, let proc = self.proc, proc.attached else { return }

            let screen = UIScreen.main.bounds.size
            let snap = esp.tick(screen: screen)

            var locked: UInt64 = 0
            if let aim = self.aim, aim.enabled, let pov = snap.pov, esp.controllerAddress != 0 {
                if let t = aim.update(snapshot: snap, pov: pov, controller: esp.controllerAddress) {
                    locked = t.address
                }
            }

            if let tweaks = self.tweaks, tweaks.enabled {
                tweaks.apply(pawn: snap.localPawn)
            }

            let now = CACurrentMediaTime()
            if self.lastTickTime > 0 {
                let delta = now - self.lastTickTime
                if delta > 0 { self.fps = 0.9 * self.fps + 0.1 * (1.0 / delta) }
            }
            self.lastTickTime = now

            DispatchQueue.main.async {
                self.onTick?(snap, locked)
            }
        }
    }
}

