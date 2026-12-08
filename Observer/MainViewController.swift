import UIKit
import AVFoundation

final class MainViewController: UIViewController {

    private let engine = ObserverEngine.shared

    // 头部
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let badge = UIView()
    private let badgeDot = UIView()
    private let badgeLabel = UILabel()

    // 取景
    private let previewCard = Card(radius: 28)
    private let previewHost = UIView()
    private let frozenView = UIImageView()
    private let crosshair = CrosshairView()
    private let zoomRail = ZoomRail()
    private let zoomReadout = UILabel()
    private let fovChip = UILabel()
    private let zoomChip = UILabel()

    // 快捷
    private let quickCrosshair = QuickButton(symbol: "scope", title: "标线")
    private let quickGrid = QuickButton(symbol: "grid", title: "网格")
    private let quickFreeze = QuickButton(symbol: "pause.fill", title: "定格")
    private let quickRuler = QuickButton(symbol: "ruler", title: "标尺")

    // 面板
    private let panel = Card()
    private lazy var rowOverlay = SwitchRow(title: "悬浮层", subtitle: "叠加于其他应用之上", isOn: engine.overlayEnabled)
    private lazy var rowPassthrough = SwitchRow(title: "触控穿透", subtitle: "不拦截手势，仅绘制", isOn: engine.passthrough)
    private lazy var rowAuto = SwitchRow(title: "自动标定", subtitle: "按帧率自适应刷新", isOn: engine.autoCalibrate)

    // 导航
    private let tabBar = TabBar()
    private var previewAttached = false

    // 透视层（高级模块）
    let espOverlay = ESPOverlayView()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.bg

        titleLabel.text = "观测者"
        titleLabel.font = Theme.font(22, .bold)
        titleLabel.textColor = Theme.ink

        subtitleLabel.text = "OBSERVER / LIVE"
        subtitleLabel.font = Theme.font(10, .semibold)
        subtitleLabel.textColor = Theme.dim

        badge.backgroundColor = Theme.mint.withAlphaComponent(0.10)
        badge.layer.cornerRadius = 14
        badge.layer.borderWidth = 1
        badge.layer.borderColor = Theme.mint.withAlphaComponent(0.32).cgColor

        badgeDot.backgroundColor = Theme.mint
        badgeDot.layer.cornerRadius = 3.5

        badgeLabel.text = "OVERLAY ON"
        badgeLabel.font = Theme.font(10, .bold)
        badgeLabel.textColor = Theme.mint

        badge.addSubview(badgeDot)
        badge.addSubview(badgeLabel)

        previewCard.backgroundColor = UIColor(red: 0.078, green: 0.094, blue: 0.125, alpha: 1)
        previewHost.clipsToBounds = true
        previewCard.addSubview(previewHost)

        frozenView.contentMode = .scaleAspectFill
        frozenView.clipsToBounds = true
        frozenView.isHidden = true
        previewCard.addSubview(frozenView)

        crosshair.showCrosshair = engine.showCrosshair
        crosshair.showGrid = engine.showGrid
        crosshair.showRuler = engine.showRuler
        previewCard.addSubview(crosshair)

        zoomRail.value = engine.zoom
        zoomRail.onChange = { [weak self] v in
            self?.engine.setZoom(v)
            self?.zoomReadout.text = String(format: "%.1f×", v)
            self?.zoomChip.text = String(format: "%.1f×", v)
        }
        previewCard.addSubview(zoomRail)

        zoomReadout.font = Theme.mono(11, .bold)
        zoomReadout.textColor = Theme.mint
        zoomReadout.text = String(format: "%.1f×", engine.zoom)
        previewCard.addSubview(zoomReadout)

        for chip in [zoomChip, fovChip] {
            chip.font = Theme.font(11, .bold)
            chip.textColor = UIColor(white: 0.88, alpha: 1)
            chip.backgroundColor = UIColor(white: 0.02, alpha: 0.60)
            chip.textAlignment = .center
            chip.layer.cornerRadius = 10
            chip.layer.masksToBounds = true
            previewCard.addSubview(chip)
        }
        zoomChip.text = String(format: "%.1f×", engine.zoom)
        zoomChip.textColor = Theme.amber
        fovChip.text = "FOV 62°"

        quickCrosshair.isOn = engine.showCrosshair
        quickGrid.isOn = engine.showGrid
        quickRuler.isOn = engine.showRuler
        quickFreeze.isOn = false

        quickCrosshair.addTarget(self, action: #selector(toggleCrosshair), for: .touchUpInside)
        quickGrid.addTarget(self, action: #selector(toggleGrid), for: .touchUpInside)
        quickRuler.addTarget(self, action: #selector(toggleRuler), for: .touchUpInside)
        quickFreeze.addTarget(self, action: #selector(toggleFreeze), for: .touchUpInside)

        rowOverlay.onChange = { [weak self] on in
            self?.engine.overlayEnabled = on
            self?.engine.applyOverlay()
            self?.engine.saveSettings()
        }
        rowPassthrough.onChange = { [weak self] on in
            self?.engine.passthrough = on
            self?.engine.applyOverlay()
            self?.engine.saveSettings()
        }
        rowAuto.onChange = { [weak self] on in
            self?.engine.autoCalibrate = on
            self?.engine.saveSettings()
        }

        panel.addSubview(rowOverlay)
        panel.addSubview(rowPassthrough)
        panel.addSubview(rowAuto)

        tabBar.onSelect = { [weak self] idx in
            self?.panel.isHidden = (idx == 0)
        }
        tabBar.onAction = { [weak self] in
            guard let self = self else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            let panel = CheatPanel(overlay: self.espOverlay)
            panel.modalPresentationStyle = .pageSheet
            self.present(panel, animated: true)
        }

        for v in [titleLabel, subtitleLabel, badge, previewCard, quickCrosshair, quickGrid,
                  quickFreeze, quickRuler, panel, tabBar] {
            view.addSubview(v)
        }

        // 悬浮窗开关
        let floatBtn = UIButton(type: .system)
        floatBtn.setTitle("悬浮", for: .normal)
        floatBtn.titleLabel?.font = Theme.font(12, .semibold)
        floatBtn.setTitleColor(Theme.mint, for: .normal)
        floatBtn.layer.borderWidth = 1
        floatBtn.layer.borderColor = Theme.mint.withAlphaComponent(0.4).cgColor
        floatBtn.layer.cornerRadius = 10
        floatBtn.frame = CGRect(x: view.bounds.width - 78, y: 56, width: 64, height: 32)
        floatBtn.autoresizingMask = [.flexibleLeftMargin, .flexibleBottomMargin]
        floatBtn.addTarget(self, action: #selector(toggleFloating), for: .touchUpInside)
        view.addSubview(floatBtn)

        espOverlay.frame = view.bounds
        espOverlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(espOverlay)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        engine.start()
        engine.applyOverlay()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()

        let w = view.bounds.width
        let safeTop = view.safeAreaInsets.top
        let safeBottom = view.safeAreaInsets.bottom

        titleLabel.frame = CGRect(x: 22, y: safeTop + 4, width: 200, height: 28)
        subtitleLabel.frame = CGRect(x: 23, y: safeTop + 33, width: 200, height: 14)

        let badgeW: CGFloat = 118
        badge.frame = CGRect(x: w - 22 - badgeW, y: safeTop + 10, width: badgeW, height: 28)
        badgeDot.frame = CGRect(x: 12, y: 10.5, width: 7, height: 7)
        badgeLabel.frame = CGRect(x: 25, y: 7, width: badgeW - 33, height: 14)

        let cardX: CGFloat = 18
        let cardW = w - 36
        let cardY = subtitleLabel.frame.maxY + 14
        let cardH: CGFloat = 326
        previewCard.frame = CGRect(x: cardX, y: cardY, width: cardW, height: cardH)
        previewHost.frame = previewCard.bounds
        frozenView.frame = previewCard.bounds
        crosshair.frame = previewCard.bounds

        zoomRail.frame = CGRect(x: cardW - 52, y: (cardH - 196) / 2, width: 40, height: 196)
        zoomReadout.frame = CGRect(x: cardW - 52 - 52, y: cardH / 2 - 7, width: 46, height: 14)
        zoomReadout.textAlignment = .right

        zoomChip.frame = CGRect(x: 14, y: cardH - 42, width: 56, height: 26)
        fovChip.frame = CGRect(x: 76, y: cardH - 42, width: 74, height: 26)

        let qY = previewCard.frame.maxY + 16
        let qW = (cardW - 30) / 4
        let qH: CGFloat = 62
        quickCrosshair.frame = CGRect(x: cardX, y: qY, width: qW, height: qH)
        quickGrid.frame = CGRect(x: cardX + qW + 10, y: qY, width: qW, height: qH)
        quickFreeze.frame = CGRect(x: cardX + (qW + 10) * 2, y: qY, width: qW, height: qH)
        quickRuler.frame = CGRect(x: cardX + (qW + 10) * 3, y: qY, width: qW, height: qH)

        let pY = qY + qH + 14
        let pW = cardW
        let pH: CGFloat = 176
        panel.frame = CGRect(x: cardX, y: pY, width: pW, height: pH)
        let rowH = (pH - 12) / 3
        for (i, row) in [rowOverlay, rowPassthrough, rowAuto].enumerated() {
            row.frame = CGRect(x: 16, y: 6 + CGFloat(i) * rowH, width: pW - 32, height: rowH)
        }

        tabBar.frame = CGRect(x: 18, y: view.bounds.height - safeBottom - 24 - 66, width: w - 36, height: 66)

        attachPreviewIfNeeded()
        syncVisuals()
    }

    // MARK: - 预览层挂载

    private func attachPreviewIfNeeded() {
        guard !previewAttached, let layer = engine.previewLayer else { return }
        layer.frame = previewHost.bounds
        previewHost.layer.insertSublayer(layer, at: 0)
        previewAttached = true
    }

    private func syncVisuals() {
        crosshair.showCrosshair = engine.showCrosshair
        crosshair.showGrid = engine.showGrid
        crosshair.showRuler = engine.showRuler
    }

    // MARK: - 动作

    @objc private func toggleCrosshair() {
        engine.showCrosshair.toggle()
        quickCrosshair.isOn = engine.showCrosshair
        engine.saveSettings()
        engine.applyOverlay()
        syncVisuals()
    }

    @objc private func toggleGrid() {
        engine.showGrid.toggle()
        quickGrid.isOn = engine.showGrid
        engine.saveSettings()
        engine.applyOverlay()
        syncVisuals()
    }

    @objc private func toggleRuler() {
        engine.showRuler.toggle()
        quickRuler.isOn = engine.showRuler
        engine.saveSettings()
        engine.applyOverlay()
        syncVisuals()
    }

    @objc private func toggleFreeze() {
        if frozenView.isHidden {
            engine.grabFrame { [weak self] image in
                guard let self = self, let img = image else { return }
                DispatchQueue.main.async {
                    self.frozenView.image = img
                    self.frozenView.isHidden = false
                    self.quickFreeze.isOn = true
                }
            }
        } else {
            frozenView.isHidden = true
            quickFreeze.isOn = false
        }
    }

    // MARK: - 悬浮窗

    @objc private func toggleFloating() {
        let ov = OBROverlay.shared
        if ov.attached {
            ov.detach()
            Diag.shared.log("悬浮窗已关闭", tag: "🪟")
            return
        }

        let ok = ov.attach(toBundleID: CheatRuntime.shared.targetBundleID)
        let privateScene = ov.usingPrivateScene
        Diag.shared.log("悬浮 attach=\(ok) privateScene=\(privateScene)", tag: "🪟")

        guard ok else {
            showAlert("悬浮窗创建失败", "FrontBoard 未接受本次 attach。\n通常是 entitlement 不足或系统版本限制。")
            return
        }

        ov.setOverlayView(FloatingOverlay.shared)

        if !privateScene {
            showAlert("已启用应用内悬浮", "当前只能在观测者自己的界面里悬浮，无法盖到游戏上。\n真正跨应用悬浮需要 FrontBoard 场景被系统接受（本机拒绝了）。")
        }
    }

    private func showAlert(_ title: String, _ message: String) {
        let a = UIAlertController(title: title, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "知道了", style: .default))
        present(a, animated: true)
    }

}
