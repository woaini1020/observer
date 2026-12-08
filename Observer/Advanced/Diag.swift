import Foundation
import UIKit

/// 轻量日志：屏幕可见 + 落盘（Documents/observer.log，可从「文件」App 取）
final class Diag {

    static let shared = Diag()

    private var lines: [String] = []
    private let queue = DispatchQueue(label: "observer.diag")
    private let maxLines = 800
    private lazy var fileURL: URL = {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return dir.appendingPathComponent("observer.log")
    }()

    private let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    func log(_ text: String, tag: String = "·") {
        let line = "[\(timeFormatter.string(from: Date()))] \(tag) \(text)"
        queue.async {
            self.lines.append(line)
            if self.lines.count > self.maxLines {
                self.lines.removeFirst(self.lines.count - self.maxLines)
            }
            self.appendToFile(line)
        }
        NSLog("[Observer] %@", text)
    }

    func clear() {
        queue.async {
            self.lines.removeAll()
            try? "".write(to: self.fileURL, atomically: true, encoding: .utf8)
        }
    }

    func text() -> String {
        queue.sync { lines.joined(separator: "\n") }
    }

    var logPath: String { fileURL.path }

    private func appendToFile(_ line: String) {
        let data = (line + "\n").data(using: .utf8) ?? Data()
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: fileURL)
        }
    }
}

// MARK: - 自检

struct CheckResult {
    let name: String
    let ok: Bool
    let detail: String

    var text: String { (ok ? "✅ " : "❌ ") + name + " — " + detail }
}

enum Diagnostics {

    /// 逐级自检：attach → GNames → GObjects → GWorld → Controller/POV → 实体 → 投影
    static func sysctlString(_ name: String) -> String {
        var size = 0
        sysctlbyname(name, nil, &size, nil, 0)
        guard size > 0 else { return "?" }
        var buf = [CChar](repeating: 0, count: size)
        sysctlbyname(name, &buf, &size, nil, 0)
        return String(cString: buf)
    }

    static func run(proc: RemoteProcess) -> [CheckResult] {
        var out: [CheckResult] = []

        // 设备与系统信息（决定能否走内核读写路线）
        let model = sysctlString("hw.machine")
        let osver = UIDevice.current.systemVersion
        let build = sysctlString("kern.osversion")
        out.append(CheckResult(name: "设备", ok: true,
                               detail: "\(model) · iOS \(osver) (\(build))"))
        out.append(CheckResult(name: "内核", ok: true,
                               detail: sysctlString("kern.version").prefix(120).description))

        // 进程外读取诊断（决定 out-of-process 方案是否可行）
        for line in OffsetScanner(proc: proc).diagnose(proc) {
            out.append(CheckResult(name: "探针", ok: !line.contains("FAIL"), detail: line))
        }

        out.append(CheckResult(name: "proc链路", ok: KernelBridge.procChain(pid: proc.pid).contains("pmap=0x0") == false,
                               detail: KernelBridge.procChain(pid: proc.pid)))

        out.append(CheckResult(name: "内核自测", ok: KernelBridge.selfTest().contains("OK"),
                               detail: KernelBridge.selfTest()))

        out.append(CheckResult(name: "内核链路", ok: KernelBridge.ready,
                               detail: KernelBridge.diagnose(pid: proc.pid)))

        out.append(CheckResult(name: "attach", ok: proc.attached,
                               detail: proc.attached ? "pid \(proc.pid)" : "未连接，先点启动"))

        // 目标进程的模块列表（判断引擎：UnityFramework=Unity，否则多为 UE/自研）
        if proc.attached {
            let imgs = proc.images()
            var mods: [String] = []
            for i in imgs.prefix(8) {
                mods.append((i.path as NSString).lastPathComponent)
            }
            // 自扫：扫自己进程（前台活跃），验证扫描器本身是否正常
        if let selfProc = { () -> RemoteProcess? in
            let p = RemoteProcess(pid: getpid())
            return p.attach() ? p : nil
        }() {
            let sc = OffsetScanner(proc: selfProc)
            let probe = sc.probeSignals(limitBytes: 32 << 20)
            let okSelf = !probe.contains("http=0") || !probe.contains("tencent=0")
            out.append(CheckResult(name: "自扫验签", ok: okSelf, detail: probe))
        }

        out.append(CheckResult(name: "读写验证", ok: proc.machHeaderProbe().contains("✅"),
                               detail: proc.machHeaderProbe()))

        out.append(CheckResult(name: "目标模块", ok: imgs.count > 0,
                                   detail: "\(imgs.count) 个 · \(mods.joined(separator: ", "))"))
        }

        // 签名权限（决定 task_for_pid 能不能用）
        let tfp = OBRProcess.hasEntitlement("task_for_pid-allow")
        let plat = OBRProcess.hasEntitlement("platform-application")
        out.append(CheckResult(name: "entitlement", ok: tfp || plat,
                               detail: "task_for_pid-allow=\(tfp ? "YES" : "NO") · platform-application=\(plat ? "YES" : "NO")"))

        // 可枚举的 App（用来确认游戏的真实 bundle id）
        let apps = OBRProcess.runningApps()
        var ids: [String] = []
        for a in apps where ids.count < 6 {
            if let bid = a["bundleID"] as? String { ids.append(bid) }
        }
        out.append(CheckResult(name: "可枚举 App", ok: apps.count > 0,
                               detail: "\(apps.count) 个 · \(ids.joined(separator: ", "))"))

        // 1. GNames
        var namesOK = false
        var namesDetail = "DFM.gNames = 0（未扫描/未保存）"
        if DFM.gNames != 0 {
            if let none = resolveName(proc: proc, index: 0) {
                namesOK = (none == "None")
                namesDetail = "index0 = \"\(none)\""
            } else {
                namesDetail = "gNames 指向 0x\(String(DFM.gNames, radix: 16))，但解析失败"
            }
        }
        out.append(CheckResult(name: "GNames", ok: namesOK, detail: namesDetail))

        // 2. GObjects
        var objectsOK = false
        var objectDetail = "DFM.gObjects = 0"
        var objects: [UInt64] = []
        if DFM.gObjects != 0 {
            let game = UEGame(proc: proc)
            objects = game.objectAddresses()
            objectsOK = objects.count > 1000
            objectDetail = "对象数 \(objects.count)"
        }
        out.append(CheckResult(name: "GObjects", ok: objectsOK, detail: objectDetail))

        // 3. 类名抽样
        var sampleOK = false
        var sampleDetail = "—"
        if objectsOK, DFM.gNames != 0 {
            let game = UEGame(proc: proc)
            var names: [String] = []
            for obj in objects.prefix(3000) {
                if let n = game.className(of: obj), !n.isEmpty {
                    names.append(n)
                    if names.count >= 6 { break }
                }
            }
            sampleOK = !names.isEmpty
            sampleDetail = names.joined(separator: " / ")
        }
        out.append(CheckResult(name: "类名解析", ok: sampleOK, detail: sampleDetail))

        // 4. GWorld → PersistentLevel → Actors
        var worldOK = false
        var worldDetail = "DFM.gWorld = 0"
        if DFM.gWorld != 0 {
            if let world = proc.read(DFM.gWorld, size: 8)?.uint64(at: 0), world != 0 {
                if let level = proc.read(world + DFM.worldPersistentLevel, size: 8)?.uint64(at: 0), level != 0,
                   let arr = proc.read(level + DFM.levelActors, size: 16) {
                    let (ptr, count) = UERead.tarray(arr, at: 0)
                    worldOK = (ptr != 0 && count > 0)
                    worldDetail = "Actors = \(count)"
                } else {
                    worldDetail = "UWorld 0x\(String(world, radix: 16)) → PersistentLevel 读取失败"
                }
            } else {
                worldDetail = "gWorld 指针为空（大厅里正常，进对局再看）"
            }
        }
        out.append(CheckResult(name: "GWorld/Actors", ok: worldOK, detail: worldDetail))

        // 5. PlayerController + CameraPOV
        var povOK = false
        var povDetail = "—"
        var pov: POV?
        if objectsOK {
            let game = UEGame(proc: proc)
            if let controller = game.localController() {
                if let p = game.cameraPOV(controller: controller) {
                    pov = p
                    povOK = p.fov > 1 && abs(p.rotation.pitch) <= 90
                    povDetail = String(format: "loc(%.0f,%.0f,%.0f) rot(%.1f,%.1f) fov %.0f",
                                       p.location.x, p.location.y, p.location.z,
                                       p.rotation.pitch, p.rotation.yaw, p.fov)
                } else {
                    povDetail = "Controller 0x\(String(controller, radix: 16)) 但 POV 读取失败"
                }
            } else {
                povDetail = "localController 未找到（检查 GameInstance 偏移 0x38 / LocalPlayer 0x30）"
            }
        }
        out.append(CheckResult(name: "CameraPOV", ok: povOK, detail: povDetail))

        // 6. 实体类名
        var actorOK = false
        var actorDetail = "—"
        if worldOK {
            let game = UEGame(proc: proc)
            let actors = game.actors()
            var pawns = 0
            var samples: [String] = []
            for a in actors.prefix(4000) {
                if let c = game.className(of: a) {
                    if DFM.pawnClassHints.contains(where: { c.contains($0) }) {
                        pawns += 1
                        if samples.count < 4 { samples.append(c) }
                    }
                }
            }
            actorOK = pawns > 0
            actorDetail = "角色类 \(pawns) 个 · \(samples.joined(separator: " / "))"
        }
        out.append(CheckResult(name: "实体筛选", ok: actorOK, detail: actorDetail))

        // 7. 投影
        var projOK = false
        var projDetail = "—"
        if let p = pov {
            let target = Vec3(x: p.location.x + 1000 * cos(p.rotation.pitch * .pi / 180) * cos(p.rotation.yaw * .pi / 180),
                              y: p.location.y + 1000 * cos(p.rotation.pitch * .pi / 180) * sin(p.rotation.yaw * .pi / 180),
                              z: p.location.z + 1000 * sin(p.rotation.pitch * .pi / 180))
            if let pt = Projection.screenPoint(world: target, pov: p, screen: UIScreen.main.bounds.size) {
                projOK = abs(pt.x - UIScreen.main.bounds.midX) < 4
                projDetail = String(format: "正前方 10m → (%.1f, %.1f)", pt.x, pt.y)
            } else {
                projDetail = "投影返回 nil（点在相机背后？）"
            }
        }
        out.append(CheckResult(name: "世界→屏幕", ok: projOK, detail: projDetail))

        // 8. ControlRotation 可读性
        var rotOK = false
        var rotDetail = "—"
        if objectsOK {
            let game = UEGame(proc: proc)
            if let controller = game.localController() {
                let size = DFM.doublePrecision ? 24 : 12
                if let data = proc.read(controller + DFM.controllerControlRotation, size: size) {
                    let r = UERead.rotator(data, at: 0)
                    rotOK = abs(r.pitch) <= 90 && abs(r.yaw) <= 400
                    rotDetail = String(format: "pitch %.1f yaw %.1f", r.pitch, r.yaw)
                } else {
                    rotDetail = "读取失败"
                }
            }
        }
        out.append(CheckResult(name: "ControlRotation", ok: rotOK, detail: rotDetail))

        return out
    }

    static func runAndLog(proc: RemoteProcess) -> String {
        let results = run(proc: proc)
        var text = ""
        for r in results {
            Diag.shared.log(r.text, tag: r.ok ? "✅" : "❌")
            text += r.text + "\n"
        }
        let passed = results.filter { $0.ok }.count
        Diag.shared.log("自检 \(passed)/\(results.count) 通过", tag: "🧪")
        return text
    }

    // MARK: - 内部

    private static func resolveName(proc: RemoteProcess, index rawIndex: Int32) -> String? {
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
}






