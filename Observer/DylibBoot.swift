import UIKit

/// dylib 模式入口：注入游戏后，只放一个悬浮按钮 + 透明绘制层
@_cdecl("observer_dylib_start")
public func observer_dylib_start() {
    DispatchQueue.main.async {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { observer_dylib_start() }
            return
        }
        DylibBoot.boot(scene: scene)
    }
}

enum DylibBoot {

    static var overlayWindow: PassthroughWindow?
    static var controlWindow: UIWindow?
    static let esp = ESPOverlayView()
    static weak var panel: CheatPanel?

    static func boot(scene: UIWindowScene) {
        guard overlayWindow == nil else { return }

        // 1) 透明绘制层：完全不接收触摸，游戏操作照常
        let ow = PassthroughWindow(windowScene: scene)
        ow.windowLevel = UIWindow.Level(rawValue: 8_000_000)
        ow.backgroundColor = .clear
        ow.isOpaque = false

        let holder = UIViewController()
        holder.view.backgroundColor = .clear
        holder.view.isUserInteractionEnabled = false
        esp.frame = UIScreen.main.bounds
        esp.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        esp.clipsToBounds = true
        holder.view.addSubview(esp)
        ow.rootViewController = holder
        ow.isHidden = false
        overlayWindow = ow

        // 2) 悬浮按钮窗口
        let cw = UIWindow(windowScene: scene)
        cw.windowLevel = UIWindow.Level(rawValue: 8_000_001)
        cw.backgroundColor = .clear
        cw.rootViewController = FloatingRoot(overlay: esp)
        cw.isHidden = false
        controlWindow = cw

        // 3) 自己是目标
        let rt = CheatRuntime.shared
        rt.selfMode = true
        rt.targetPid = Int32(getpid())
        rt.targetBundleID = Bundle.main.bundleIdentifier ?? "self"

        rt.onTick = { snap, locked in
            DylibBoot.esp.snapshot = snap
            DylibBoot.esp.lockedAddress = locked
        }

        Diag.shared.log("已注入 \(Bundle.main.bundleIdentifier ?? "?") · pid \(getpid())", tag: "💉")
    }
}

/// 只把触摸交给按钮，其余全部穿透
final class PassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
}

/// 悬浮按钮 + 面板入口
final class FloatingRoot: UIViewController {

    private let overlay: ESPOverlayView
    private let button = UIButton(type: .system)
    private var panel: CheatPanel?

    init(overlay: ESPOverlayView) {
        self.overlay = overlay
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = UIView(frame: UIScreen.main.bounds)
        root.backgroundColor = .clear
        view = root

        button.setTitle("观", for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 18, weight: .bold)
        button.setTitleColor(UIColor(red: 0.02, green: 0.08, blue: 0.06, alpha: 1), for: .normal)
        button.backgroundColor = UIColor(red: 0.36, green: 0.94, blue: 0.72, alpha: 0.92)
        button.layer.cornerRadius = 27
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.35
        button.layer.shadowRadius = 8
        button.layer.shadowOffset = CGSize(width: 0, height: 3)
        button.frame = CGRect(x: UIScreen.main.bounds.width - 74, y: 180, width: 54, height: 54)
        button.addTarget(self, action: #selector(openPanel), for: .touchUpInside)
        root.addSubview(button)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
        button.addGestureRecognizer(pan)
    }

    @objc private func drag(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: view)
        button.center = CGPoint(x: button.center.x + d.x, y: button.center.y + d.y)
        g.setTranslation(.zero, in: view)
    }

    @objc private func openPanel() {
        let p = CheatPanel(overlay: overlay)
        p.modalPresentationStyle = .pageSheet
        if let sheet = p.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(p, animated: true)
        panel = p
    }
}

