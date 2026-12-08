import Foundation
import Darwin

// proc_listpids 在 iOS 上可用，但需要自己声明
@_silgen_name("proc_listpids")
private func obr_proc_listpids(_ type: UInt32, _ typeinfo: UInt32,
                               _ buffer: UnsafeMutableRawPointer?, _ buffersize: Int32) -> Int32

struct ProbeEntry {
    let pid: Int32
    let path: String

    var shortName: String {
        let last = (path as NSString).lastPathComponent
        return last.isEmpty ? path : last
    }
}

/// 沙盒下唯一可行的进程发现方式：
///   1. proc_listpids 拿全部 pid（不需要权限）
///   2. 逐个 task_for_pid；能成功说明有权限，进而能读该进程的模块路径
///   3. 路径里就能看出是不是目标游戏
enum ProcessProbe {

    static func snapshot(maxPids: Int = 500) -> [ProbeEntry] {
        var pids = [Int32](repeating: 0, count: 8192)
        let byteCount = pids.withUnsafeMutableBytes { raw -> Int32 in
            guard let base = raw.baseAddress else { return 0 }
            return obr_proc_listpids(1, 0, base, Int32(raw.count))   // 1 = PROC_ALL_PIDS
        }
        guard byteCount > 0 else { return [] }

        let count = Int(byteCount) / MemoryLayout<Int32>.size
        var out: [ProbeEntry] = []
        var tried = 0

        for i in 0..<min(count, maxPids) {
            let p = pids[i]
            guard p > 1, Int32(p) != getpid() else { continue }
            tried += 1

            let proc = RemoteProcess(pid: pid_t(p))
            guard proc.attach() else { continue }

            // 优先取第一个镜像（主可执行文件）的路径
            let images = proc.images()
            if let main = images.first, !main.path.isEmpty {
                out.append(ProbeEntry(pid: p, path: main.path))
            }
            // deinit 会 deallocate task port
        }

        if out.isEmpty && tried > 0 {
            Diag.shared.log("探测了 \(tried) 个 pid，全部 attach 失败 → 缺 task_for_pid 权限", tag: "⚠️")
        } else {
            Diag.shared.log("探测 \(tried) 个 pid，可读 \(out.count) 个", tag: "🔍")
        }
        return out
    }

    /// 按关键字挑出游戏
    static func match(_ list: [ProbeEntry], keywords: [String]) -> [ProbeEntry] {
        let keys = keywords.map { $0.lowercased() }
        return list.filter { e in
            let p = e.path.lowercased()
            return keys.contains { p.contains($0) }
        }
    }
}
