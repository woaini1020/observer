import UIKit

/// dylib 模式入口：注入到游戏进程后，在自己进程里开一个悬浮面板
@_cdecl("observer_dylib_start")
public func observer_dylib_start() {
    DispatchQueue.main.async {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else {
            NSLog("[Observer] 没有 windowScene，稍后重试")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                observer_dylib_start()
            }
            return
        }

        let win = UIWindow(windowScene: scene)
        win.windowLevel = UIWindow.Level(rawValue: 9_000_000)
        win.backgroundColor = .clear
        win.rootViewController = MainViewController()
        win.makeKeyAndVisible()
        DylibBoot.window = win

        // 注入模式下目标就是自己：attach 自己永远有权限
        CheatRuntime.shared.targetPid = Int32(getpid())
        CheatRuntime.shared.targetBundleID = Bundle.main.bundleIdentifier ?? "self"
        CheatRuntime.shared.selfMode = true
        Diag.shared.log("已注入 \(Bundle.main.bundleIdentifier ?? "?") pid \(getpid())", tag: "💉")
    }
}

enum DylibBoot {
    static var window: UIWindow?
}
