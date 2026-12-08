import UIKit

/// 玻璃卡片
final class Card: UIView {
    init(radius: CGFloat = Theme.cardRadius) {
        super.init(frame: .zero)
        backgroundColor = Theme.panel
        layer.cornerRadius = radius
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = Theme.stroke.cgColor
        layer.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// 设置行：标题 + 说明 + 开关
final class SwitchRow: UIView {

    var onChange: ((Bool) -> Void)?
    private let titleLabel = UILabel()
    private let subLabel = UILabel()
    private let toggle = UISwitch()

    var isOn: Bool {
        get { toggle.isOn }
        set { toggle.setOn(newValue, animated: false) }
    }

    init(title: String, subtitle: String, isOn: Bool) {
        super.init(frame: .zero)

        titleLabel.text = title
        titleLabel.font = Theme.font(14, .semibold)
        titleLabel.textColor = Theme.ink

        subLabel.text = subtitle
        subLabel.font = Theme.font(11, .regular)
        subLabel.textColor = Theme.dim

        toggle.isOn = isOn
        toggle.onTintColor = Theme.mint
        toggle.addTarget(self, action: #selector(switched), for: .valueChanged)

        addSubview(titleLabel)
        addSubview(subLabel)
        addSubview(toggle)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let h = bounds.height
        toggle.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
        let tw = toggle.bounds.width * 0.9
        toggle.frame = CGRect(x: bounds.width - tw, y: (h - toggle.bounds.height * 0.9) / 2,
                              width: tw, height: toggle.bounds.height * 0.9)
        titleLabel.frame = CGRect(x: 0, y: h / 2 - 17, width: bounds.width - tw - 12, height: 20)
        subLabel.frame = CGRect(x: 0, y: h / 2 + 2, width: bounds.width - tw - 12, height: 16)
    }

    @objc private func switched() {
        onChange?(toggle.isOn)
    }
}

/// 快捷动作按钮
final class QuickButton: UIControl {

    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private var onColor: UIColor { Theme.mint }

    var isOn: Bool = false {
        didSet { refresh() }
    }

    init(symbol: String, title: String) {
        super.init(frame: .zero)
        backgroundColor = Theme.panel
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = Theme.stroke.cgColor
        clipsToBounds = true

        let config = UIImage.SymbolConfiguration(pointSize: 16, weight: .medium)
        iconView.image = UIImage(systemName: symbol, withConfiguration: config)
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false

        titleLabel.text = title
        titleLabel.font = Theme.font(11, .semibold)
        titleLabel.textAlignment = .center
        titleLabel.isUserInteractionEnabled = false

        addSubview(iconView)
        addSubview(titleLabel)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        iconView.frame = CGRect(x: (bounds.width - 20) / 2, y: bounds.height / 2 - 19, width: 20, height: 20)
        titleLabel.frame = CGRect(x: 0, y: bounds.height / 2 + 4, width: bounds.width, height: 14)
    }

    private func refresh() {
        let color = isOn ? onColor : UIColor(white: 0.82, alpha: 1)
        iconView.tintColor = color
        titleLabel.textColor = isOn ? onColor : UIColor(white: 0.80, alpha: 1)
        backgroundColor = isOn ? Theme.mint.withAlphaComponent(0.10) : Theme.panel
        layer.borderColor = (isOn ? Theme.mint.withAlphaComponent(0.34) : Theme.stroke).cgColor
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.65 : 1.0 }
    }
}

/// 竖向变焦轨（1×–8×）
final class ZoomRail: UIControl {

    var value: CGFloat = 1.0 {
        didSet { setNeedsDisplay(); setNeedsLayout() }
    }
    var onChange: ((CGFloat) -> Void)?

    private let knob = UIView()
    private let knobLabel = UILabel()
    private var panning = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0.02, alpha: 0.55)
        layer.cornerRadius = 20
        layer.borderWidth = 1
        layer.borderColor = Theme.stroke.cgColor
        clipsToBounds = true

        knob.backgroundColor = Theme.mint
        knob.layer.cornerRadius = 15
        knob.isUserInteractionEnabled = false
        knobLabel.font = Theme.mono(9, .black)
        knobLabel.textColor = UIColor(red: 0.02, green: 0.08, blue: 0.06, alpha: 1)
        knobLabel.textAlignment = .center
        knob.addSubview(knobLabel)
        addSubview(knob)

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        knobLabel.frame = CGRect(x: 0, y: (30 - 12) / 2, width: 30, height: 12)
        let travel = bounds.height - 40
        let t = (value - 1.0) / 7.0
        let y = 20 + travel * (1.0 - t)
        knob.frame = CGRect(x: (bounds.width - 30) / 2, y: y - 15, width: 30, height: 30)
        knobLabel.text = String(format: "%.1f", value)
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState()
        let x = rect.midX
        for i in 0...6 {
            let y = 24 + (rect.height - 48) * CGFloat(i) / 6.0
            let w: CGFloat = (i % 2 == 0) ? 12 : 7
            UIColor(white: 1, alpha: 0.20).setStroke()
            let p = UIBezierPath()
            p.move(to: CGPoint(x: x - w / 2, y: y))
            p.addLine(to: CGPoint(x: x + w / 2, y: y))
            p.lineWidth = 1
            p.stroke()
        }
        ctx.restoreGState()
    }

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        let travel = bounds.height - 40
        guard travel > 0 else { return }
        let dy = g.translation(in: self).y
        g.setTranslation(.zero, in: self)
        let delta = -dy / travel * 7.0
        value = max(1.0, min(8.0, value + delta))
        onChange?(value)
    }

    @objc private func handleTap(_ g: UITapGestureRecognizer) {
        let p = g.location(in: self)
        let t = 1.0 - (p.y - 20) / max(bounds.height - 40, 1)
        value = max(1.0, min(8.0, 1.0 + t * 7.0))
        onChange?(value)
    }
}

/// 底部胶囊导航
final class TabBar: UIView {

    var onSelect: ((Int) -> Void)?
    var onAction: (() -> Void)?

    private var tabs: [UIButton] = []
    private let actionButton = UIButton(type: .system)
    private let titles = ["视野", "标线", "工具", "参数"]
    private let symbols = ["scope", "plus.viewfinder", "slider.horizontal.3", "gearshape"]
    private var selected = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.panel.withAlphaComponent(0.92)
        layer.cornerRadius = 24
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        layer.borderColor = Theme.stroke.cgColor
        layer.masksToBounds = true

        for (i, title) in titles.enumerated() {
            let b = UIButton(type: .system)
            b.tag = i
            b.setTitle(title, for: .normal)
            b.titleLabel?.font = Theme.font(10, .semibold)
            b.setImage(UIImage(systemName: symbols[i], withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)), for: .normal)
            b.tintColor = Theme.faint
            b.setTitleColor(Theme.faint, for: .normal)
            b.addTarget(self, action: #selector(tabTapped(_:)), for: .touchUpInside)
            b.contentHorizontalAlignment = .center
            b.imageEdgeInsets = UIEdgeInsets(top: 0, left: 0, bottom: 14, right: 0)
            b.titleEdgeInsets = UIEdgeInsets(top: 26, left: -18, bottom: 0, right: 0)
            addSubview(b)
            tabs.append(b)
        }

        actionButton.backgroundColor = Theme.mint
        actionButton.layer.cornerRadius = 16
        actionButton.tintColor = UIColor(red: 0.02, green: 0.08, blue: 0.06, alpha: 1)
        actionButton.setImage(UIImage(systemName: "plus",
                                      withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .bold)),
                              for: .normal)
        actionButton.addTarget(self, action: #selector(actionTapped), for: .touchUpInside)
        addSubview(actionButton)

        select(0)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let slot = bounds.width / 5.0
        var x: CGFloat = 0
        for (i, b) in tabs.enumerated() {
            let idx = i < 2 ? i : i + 1
            x = CGFloat(idx) * slot
            b.frame = CGRect(x: x, y: 6, width: slot, height: bounds.height - 12)
            _ = i
        }
        actionButton.frame = CGRect(x: bounds.midX - 26, y: bounds.midY - 26, width: 52, height: 52)
    }

    func select(_ index: Int) {
        selected = index
        for b in tabs {
            let on = (b.tag == index)
            b.tintColor = on ? Theme.mint : Theme.faint
            b.setTitleColor(on ? Theme.mint : Theme.faint, for: .normal)
        }
    }

    @objc private func tabTapped(_ sender: UIButton) {
        select(sender.tag)
        onSelect?(sender.tag)
    }

    @objc private func actionTapped() {
        onAction?()
    }
}

/// 带数值显示的滑杆行（面板用）
final class SliderRow: UIView {

    var onChange: ((CGFloat) -> Void)?
    private let titleLabel = UILabel()
    private let valueLabel = UILabel()
    private let slider = UISlider()
    private let formatter: String

    init(title: String, min minValue: Float, max maxValue: Float, value: Float, format: String) {
        self.formatter = format
        super.init(frame: .zero)

        titleLabel.text = title
        titleLabel.font = Theme.font(13, .semibold)
        titleLabel.textColor = Theme.ink

        valueLabel.font = Theme.mono(12, .bold)
        valueLabel.textColor = Theme.mint
        valueLabel.textAlignment = .right
        valueLabel.text = String(format: format, value)

        slider.minimumValue = minValue
        slider.maximumValue = maxValue
        slider.value = value
        slider.minimumTrackTintColor = Theme.mint
        slider.maximumTrackTintColor = UIColor(white: 1, alpha: 0.12)
        slider.addTarget(self, action: #selector(changed), for: .valueChanged)

        addSubview(titleLabel)
        addSubview(valueLabel)
        addSubview(slider)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        titleLabel.frame = CGRect(x: 0, y: 0, width: bounds.width * 0.5, height: 18)
        valueLabel.frame = CGRect(x: bounds.width * 0.5, y: 0, width: bounds.width * 0.5, height: 18)
        slider.frame = CGRect(x: 0, y: 20, width: bounds.width, height: 26)
    }

    var value: CGFloat { CGFloat(slider.value) }

    @objc private func changed() {
        valueLabel.text = String(format: formatter, slider.value)
        onChange?(CGFloat(slider.value))
    }
}
