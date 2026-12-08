import UIKit

/// 透视绘制层：人物（方框/血量/武器/名称/距离/骨骼）+ 物资标签 + 自瞄范围圈
final class ESPOverlayView: UIView {

    var snapshot = ESPSnapshot() { didSet { setNeedsDisplay() } }
    var lockedAddress: UInt64 = 0 { didSet { setNeedsDisplay() } }
    var fovRadius: CGFloat = 0 { didSet { setNeedsDisplay() } }

    // 显隐开关（面板控制）
    var showBox = true
    var showName = true
    var showDistance = true
    var showBones = false
    var showHealth = true
    var showWeapon = true
    var showItems = true
    var showFOVRing = true

    var boxColor = UIColor(red: 0.36, green: 0.94, blue: 0.72, alpha: 1)
    var lockColor = UIColor(red: 1.0, green: 0.42, blue: 0.38, alpha: 1)
    var enemyColor = UIColor(red: 1.0, green: 0.42, blue: 0.38, alpha: 1)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState()

        if showFOVRing, fovRadius > 1 {
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let r = CGRect(x: c.x - fovRadius, y: c.y - fovRadius,
                           width: fovRadius * 2, height: fovRadius * 2)
            UIColor.white.withAlphaComponent(0.14).setStroke()
            UIBezierPath(ovalIn: r).stroke()
        }

        if showItems {
            for item in snapshot.items {
                drawItem(item)
            }
        }

        for t in snapshot.players {
            drawPlayer(t)
        }

        ctx.restoreGState()
    }

    // MARK: - 人物

    private func drawPlayer(_ t: ESPTarget) {
        let locked = (t.address == lockedAddress)
        let color = locked ? lockColor : boxColor

        let head = t.headPoint, foot = t.footPoint
        let h = max(foot.y - head.y, 12)
        let w = h * 0.42
        let box = CGRect(x: head.x - w / 2, y: head.y, width: w, height: h)

        if showBox {
            let p = UIBezierPath(rect: box)
            color.setStroke()
            p.lineWidth = 1.2
            p.stroke()

            let corner: CGFloat = min(8, w / 3)
            let corners: [(CGPoint, CGFloat, CGFloat)] = [
                (CGPoint(x: box.minX, y: box.minY), 1, 1),
                (CGPoint(x: box.maxX, y: box.minY), -1, 1),
                (CGPoint(x: box.minX, y: box.maxY), 1, -1),
                (CGPoint(x: box.maxX, y: box.maxY), -1, -1)
            ]
            for (pt, dx, dy) in corners {
                let q = UIBezierPath()
                q.move(to: CGPoint(x: pt.x + dx * corner, y: pt.y))
                q.addLine(to: pt)
                q.addLine(to: CGPoint(x: pt.x, y: pt.y + dy * corner))
                q.lineWidth = 2
                q.stroke()
            }
        }

        if showBones, t.bones.count >= 2 {
            let p = UIBezierPath()
            p.move(to: t.bones[0])
            for pt in t.bones.dropFirst() { p.addLine(to: pt) }
            color.withAlphaComponent(0.5).setStroke()
            p.lineWidth = 1
            p.stroke()
        }

        // 血量条（左侧竖条）
        if showHealth, t.status.maxHp > 1 {
            let barW: CGFloat = 3
            let barX = box.minX - 6
            let bg = UIBezierPath(roundedRect: CGRect(x: barX, y: box.minY, width: barW, height: h),
                                  cornerRadius: 1.5)
            UIColor(white: 0, alpha: 0.45).setFill()
            bg.fill()

            let ratio = CGFloat(t.status.hpRatio)
            let hpRect = CGRect(x: barX, y: box.minY + h * (1 - ratio), width: barW, height: h * ratio)
            let hpColor = ratio > 0.6 ? UIColor(red: 0.36, green: 0.94, blue: 0.72, alpha: 1)
                                      : (ratio > 0.3 ? UIColor(red: 1, green: 0.72, blue: 0.32, alpha: 1)
                                                     : UIColor(red: 1, green: 0.42, blue: 0.38, alpha: 1))
            hpColor.setFill()
            UIBezierPath(roundedRect: hpRect, cornerRadius: 1.5).fill()

            if t.status.armor > 0 {
                let armorRatio = CGFloat(min(1, t.status.armor / 100))
                UIColor(red: 0.55, green: 0.78, blue: 1.0, alpha: 0.85).setFill()
                UIBezierPath(roundedRect: CGRect(x: barX - 4, y: box.maxY - h * armorRatio,
                                                 width: 2, height: h * armorRatio),
                             cornerRadius: 1).fill()
            }
        }

        // 名称 + 距离
        var topY = head.y - 16
        if showName, !t.name.isEmpty {
            drawText(t.name, at: CGPoint(x: head.x, y: topY), color: color, size: 10, center: true)
            topY -= 12
        }
        if showWeapon, !t.status.weapon.isEmpty {
            drawText(t.status.weapon, at: CGPoint(x: head.x, y: topY), color: UIColor(white: 0.85, alpha: 1),
                     size: 9, center: true)
        }
        if showDistance {
            let text = String(format: "%.0fm", t.distance / 100.0)
            drawText(text, at: CGPoint(x: box.maxX + 3, y: box.maxY - 10),
                     color: UIColor.white.withAlphaComponent(0.8), size: 9, center: false)
        }
    }

    // MARK: - 物资

    private func drawItem(_ item: WorldItem) {
        let color = item.kind.color
        let s = UIBezierPath(ovalIn: CGRect(x: item.point.x - 2, y: item.point.y - 2, width: 4, height: 4))
        color.setFill()
        s.fill()

        let label = "\(item.kind.rawValue)·\(item.name)"
        drawText(label, at: CGPoint(x: item.point.x + 6, y: item.point.y - 6), color: color, size: 8, center: false)

        let d = String(format: "%.0fm", item.distance / 100.0)
        drawText(d, at: CGPoint(x: item.point.x + 6, y: item.point.y + 4),
                 color: UIColor.white.withAlphaComponent(0.6), size: 7, center: false)
    }

    // MARK: - 文字

    private func drawText(_ text: String, at point: CGPoint, color: UIColor,
                          size: CGFloat, center: Bool) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: color
        ]
        let s = text as NSString
        let sz = s.size(withAttributes: attrs)
        let x = center ? point.x - sz.width / 2 : point.x
        s.draw(at: CGPoint(x: x, y: point.y), withAttributes: attrs)
    }
}
