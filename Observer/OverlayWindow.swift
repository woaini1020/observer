import UIKit

/// 悬浮层窗口：高于状态栏，默认完全穿透触摸
final class OverlayWindow: UIWindow {

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled else { return nil }
        return super.hitTest(point, with: event)
    }

    override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        windowLevel = UIWindow.Level(rawValue: UIWindow.Level.statusBar.rawValue + 1)
        backgroundColor = .clear
        isOpaque = false
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
}

/// 悬浮层内容：只绘制，不响应点击
final class OverlayController: UIViewController {

    private let engine: ObserverEngine
    private let crosshair = CrosshairView()

    init(engine: ObserverEngine) {
        self.engine = engine
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = UIView(frame: UIScreen.main.bounds)
        root.backgroundColor = .clear
        root.isUserInteractionEnabled = false
        crosshair.style = .overlay
        crosshair.frame = root.bounds
        crosshair.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        root.addSubview(crosshair)
        view = root
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sync()
    }

    func sync() {
        crosshair.showCrosshair = engine.showCrosshair
        crosshair.showGrid = engine.showGrid
        crosshair.showRuler = engine.showRuler
    }
}

