import UIKit

/// 悬浮窗：显示在游戏画面之上（通过 FrontBoard 场景），可拖动的小球 + 折叠控制面板
final class FloatingOverlay: UIView {

    static let shared = FloatingOverlay()

    private let ball = UIButton(type: .system)
    private let card = UIView()
    private let startButton = UIButton(type: .system)
    private let esp = ESPOverlayView()

    private var expanded = false
    private var switches: [(UISwitch, String)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        build()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: - 构建

    private func build() {
        // 绘制层：不拦触摸
        esp.frame = UIScreen.main.bounds
        esp.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        esp.isUserInteractionEnabled = false
        addSubview(esp)
        CheatRuntime.shared.onTick = { [weak self] snap, locked in
            self?.esp.snapshot = snap
            self?.esp.lockedAddress = locked
        }

        // 小球
        ball.frame = CGRect(x: UIScreen.main.bounds.width - 68, y: 140, width: 52, height: 52)
        ball.layer.cornerRadius = 26
        ball.backgroundColor = Theme.mint.withAlphaComponent(0.92)
        ball.setTitle("观", for: .normal)
        ball.setTitleColor(UIColor(red: 0.02, green: 0.10, blue: 0.07, alpha: 1), for: .normal)
        ball.titleLabel?.font = .systemFont(ofSize: 17, weight: .bold)
        ball.layer.shadowColor = UIColor.black.cgColor
        ball.layer.shadowOpacity = 0.4
        ball.layer.shadowRadius = 8
        ball.layer.shadowOffset = CGSize(width: 0, height: 3)
        ball.addTarget(self, action: #selector(toggleCard), for: .touchUpInside)
        ball.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragBall(_:))))
        addSubview(ball)

        // 折叠面板
        card.frame = CGRect(x: 12, y: 200, width: 258, height: 300)
        card.backgroundColor = Theme.panel.withAlphaComponent(0.96)
        card.layer.cornerRadius = 16
        card.layer.borderWidth = 1
        card.layer.borderColor = Theme.mint.withAlphaComponent(0.25).cgColor
        card.isHidden = true
        addSubview(card)

        let title = UILabel(frame: CGRect(x: 14, y: 10, width: 180, height: 20))
        title.text = "观测者 · 悬浮"
        title.font = Theme.font(13, .bold)
        title.textColor = Theme.ink
        card.addSubview(title)

        let close = UIButton(type: .system)
        close.frame = CGRect(x: card.bounds.width - 38, y: 6, width: 30, height: 26)
        close.setTitle("×", for: .normal)
        close.setTitleColor(Theme.dim, for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 20, weight: .medium)
        close.addTarget(self, action: #selector(toggleCard), for: .touchUpInside)
        card.addSubview(close)

        let rows: [(String, Bool, Selector)] = [
            ("实体方框", true, #selector(toggleBox(_:))),
            ("玩家名称", true, #selector(toggleName(_:))),
            ("距离显示", true, #selector(toggleDist(_:))),
            ("血量显示", true, #selector(toggleHP(_:))),
            ("物资透视", true, #selector(toggleItems(_:)))
        ]

        var y: CGFloat = 40
        for (text, on, sel) in rows {
            let label = UILabel(frame: CGRect(x: 14, y: y, width: 140, height: 30))
            label.text = text
            label.font = Theme.font(13, .regular)
            label.textColor = Theme.ink
            card.addSubview(label)

            let sw = UISwitch(frame: CGRect(x: card.bounds.width - 62, y: y + 1, width: 51, height: 31))
            sw.isOn = on
            sw.onTintColor = Theme.mint
            sw.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            sw.addTarget(self, action: sel, for: .valueChanged)
            card.addSubview(sw)
            switches.append((sw, text))
            y += 40
        }

        startButton.frame = CGRect(x: 14, y: y + 6, width: card.bounds.width - 28, height: 40)
        startButton.setTitle("启动", for: .normal)
        startButton.titleLabel?.font = Theme.font(14, .bold)
        startButton.setTitleColor(UIColor(red: 0.02, green: 0.10, blue: 0.07, alpha: 1), for: .normal)
        startButton.backgroundColor = Theme.mint
        startButton.layer.cornerRadius = 12
        startButton.addTarget(self, action: #selector(toggleRun), for: .touchUpInside)
        card.addSubview(startButton)
    }

    // MARK: - 交互

    @objc private func dragBall(_ g: UIPanGestureRecognizer) {
        let d = g.translation(in: self)
        var c = ball.center
        c.x += d.x
        c.y += d.y
        c.x = max(34, min(bounds.width - 34, c.x))
        c.y = max(60, min(bounds.height - 60, c.y))
        ball.center = c
        g.setTranslation(.zero, in: self)
    }

    @objc private func toggleCard() {
        expanded.toggle()
        card.isHidden = !expanded
        if expanded {
            var f = card.frame
            f.origin.x = max(8, min(bounds.width - f.width - 8, ball.center.x - f.width / 2))
            f.origin.y = min(bounds.height - f.height - 20, ball.center.y + 40)
            card.frame = f
        }
    }

    @objc private func toggleBox(_ s: UISwitch) { esp.showBox = s.isOn; esp.setNeedsDisplay() }
    @objc private func toggleName(_ s: UISwitch) { esp.showName = s.isOn; esp.setNeedsDisplay() }
    @objc private func toggleDist(_ s: UISwitch) { esp.showDistance = s.isOn; esp.setNeedsDisplay() }
    @objc private func toggleHP(_ s: UISwitch) { esp.showHealth = s.isOn; esp.setNeedsDisplay() }
    @objc private func toggleItems(_ s: UISwitch) {
        esp.showItems = s.isOn
        CheatRuntime.shared.itemsEnabled = s.isOn
        esp.setNeedsDisplay()
    }

    @objc private func toggleRun() {
        let rt = CheatRuntime.shared
        if rt.running {
            rt.stop()
            startButton.setTitle("启动", for: .normal)
        } else {
            rt.targetBundleID = "com.tencent.tmgp.dfm"
            _ = rt.start()
            startButton.setTitle(rt.running ? "停止" : "启动", for: .normal)
        }
    }
}
