import UIKit

/// 标线 / 网格 / 标尺绘制层
final class CrosshairView: UIView {

    enum Style {
        case preview   // 取景卡内
        case overlay   // 整屏悬浮
    }

    var style: Style = .preview {
        didSet { setNeedsDisplay() }
    }

    var showCrosshair = true { didSet { setNeedsDisplay() } }
    var showGrid = false { didSet { setNeedsDisplay() } }
    var showRuler = false { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let accent = Theme.mint
        let dark = UIColor(white: 0.0, alpha: 0.55)
        let lw: CGFloat = style == .preview ? 1.2 : 1.4

        // 网格：三分线 + 中心短距刻线
        if showGrid {
            ctx.saveGState()
            let gridColor = UIColor(white: 1.0, alpha: 0.16)
            gridColor.setStroke()
            let path = UIBezierPath()
            for i in 1...2 {
                let x = rect.minX + rect.width * CGFloat(i) / 3.0
                path.move(to: CGPoint(x: x, y: rect.minY))
                path.addLine(to: CGPoint(x: x, y: rect.maxY))
                let y = rect.minY + rect.height * CGFloat(i) / 3.0
                path.move(to: CGPoint(x: rect.minX, y: y))
                path.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            path.lineWidth = lw
            path.stroke()
            ctx.restoreGState()
        }

        // 标尺：底部刻度条
        if showRuler {
            ctx.saveGState()
            let barHeight: CGFloat = style == .preview ? 22 : 28
            let y = rect.maxY - barHeight - 10
            let barRect = CGRect(x: 14, y: y, width: rect.width - 74, height: barHeight)
            UIColor(white: 0, alpha: 0.42).setFill()
            UIBezierPath(roundedRect: barRect, cornerRadius: 8).fill()

            let ticks = 21
            for i in 0..<ticks {
                let px = barRect.minX + 8 + (barRect.width - 16) * CGFloat(i) / CGFloat(ticks - 1)
                let big = (i % 5 == 0)
                let h: CGFloat = big ? 12 : 6
                let c = big ? UIColor(white: 1, alpha: 0.85) : UIColor(white: 1, alpha: 0.35)
                c.setStroke()
                let p = UIBezierPath()
                p.move(to: CGPoint(x: px, y: barRect.maxY - 5))
                p.addLine(to: CGPoint(x: px, y: barRect.maxY - 5 - h))
                p.lineWidth = 1
                p.stroke()
            }
            ctx.restoreGState()
        }

        guard showCrosshair else { return }

        // 十字标线（带缺口 + 中心环 + 四向短距）
        ctx.saveGState()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let gap: CGFloat = 14
        let arm: CGFloat = style == .preview ? 34 : 46

        let shadow = UIBezierPath()
        shadow.move(to: CGPoint(x: center.x, y: center.y - gap - arm))
        shadow.addLine(to: CGPoint(x: center.x, y: center.y - gap))
        shadow.move(to: CGPoint(x: center.x, y: center.y + gap))
        shadow.addLine(to: CGPoint(x: center.x, y: center.y + gap + arm))
        shadow.move(to: CGPoint(x: center.x - gap - arm, y: center.y))
        shadow.addLine(to: CGPoint(x: center.x - gap, y: center.y))
        shadow.move(to: CGPoint(x: center.x + gap, y: center.y))
        shadow.addLine(to: CGPoint(x: center.x + gap + arm, y: center.y))
        dark.setStroke()
        shadow.lineWidth = lw + 2.2
        shadow.stroke()

        let cross = UIBezierPath()
        cross.move(to: CGPoint(x: center.x, y: center.y - gap - arm))
        cross.addLine(to: CGPoint(x: center.x, y: center.y - gap))
        cross.move(to: CGPoint(x: center.x, y: center.y + gap))
        cross.addLine(to: CGPoint(x: center.x, y: center.y + gap + arm))
        cross.move(to: CGPoint(x: center.x - gap - arm, y: center.y))
        cross.addLine(to: CGPoint(x: center.x - gap, y: center.y))
        cross.move(to: CGPoint(x: center.x + gap, y: center.y))
        cross.addLine(to: CGPoint(x: center.x + gap + arm, y: center.y))
        UIColor(white: 1, alpha: 0.92).setStroke()
        cross.lineWidth = lw
        cross.stroke()

        // 中心环
        let ring = UIBezierPath(ovalIn: CGRect(x: center.x - 9, y: center.y - 9, width: 18, height: 18))
        accent.setStroke()
        ring.lineWidth = lw + 0.4
        ring.stroke()

        // 中心点
        accent.setFill()
        UIBezierPath(ovalIn: CGRect(x: center.x - 1.6, y: center.y - 1.6, width: 3.2, height: 3.2)).fill()

        ctx.restoreGState()
    }
}
