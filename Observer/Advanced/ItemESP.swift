import Foundation
import CoreGraphics
import UIKit

enum ItemKind: String, CaseIterable {
    case weapon = "武器"
    case ammo = "弹药"
    case armor = "护甲"
    case medical = "医疗"
    case valuable = "贵重"
    case container = "容器"
    case unknown = "物资"

    var color: UIColor {
        switch self {
        case .weapon: return UIColor(red: 1.00, green: 0.72, blue: 0.32, alpha: 1)
        case .ammo: return UIColor(red: 0.98, green: 0.86, blue: 0.42, alpha: 1)
        case .armor: return UIColor(red: 0.55, green: 0.78, blue: 1.00, alpha: 1)
        case .medical: return UIColor(red: 1.00, green: 0.48, blue: 0.48, alpha: 1)
        case .valuable: return UIColor(red: 0.85, green: 0.62, blue: 1.00, alpha: 1)
        case .container: return UIColor(white: 0.75, alpha: 1)
        case .unknown: return UIColor(red: 0.36, green: 0.94, blue: 0.72, alpha: 1)
        }
    }
}

struct WorldItem {
    let address: UInt64
    var name: String
    var kind: ItemKind = .unknown
    var distance: Double = 0
    var point: CGPoint = .zero
}

/// 物资表：按类名抓地上的掉落物 / 容器，投影后交给绘制层
final class ItemESP {

    private let proc: RemoteProcess
    private let game: UEGame

    var enabled = true
    var maxDistance: Double = DFM.itemMaxDistance
    var kindFilter: Set<ItemKind> = Set(ItemKind.allCases)

    init(proc: RemoteProcess, game: UEGame) {
        self.proc = proc
        self.game = game
    }

    func tick(pov: POV, screen: CGSize) -> [WorldItem] {
        guard enabled else { return [] }
        var out: [WorldItem] = []

        for actor in game.actors() {
            guard let cls = game.className(of: actor) else { continue }
            guard DFM.itemClassHints.contains(where: { cls.contains($0) }) else { continue }

            guard let loc = game.actorLocation(actor) else { continue }
            let dist = loc.distance(to: pov.location)
            guard dist > 0.5, dist <= maxDistance else { continue }

            let kind = classify(cls)
            guard kindFilter.contains(kind) else { continue }

            var name = game.nameObject(of: actor) ?? ""
            if name.isEmpty { name = cls }
            name = clean(name)

            guard let pt = Projection.screenPoint(world: loc, pov: pov, screen: screen) else { continue }
            out.append(WorldItem(address: actor, name: name, kind: kind, distance: dist, point: pt))
        }
        out.sort { $0.distance < $1.distance }
        return Array(out.prefix(80))
    }

    private func classify(_ cls: String) -> ItemKind {
        let c = cls.lowercased()
        if c.contains("weapon") || c.contains("gun") || c.contains("rifle") { return .weapon }
        if c.contains("ammo") || c.contains("bullet") { return .ammo }
        if c.contains("armor") || c.contains("vest") || c.contains("helmet") { return .armor }
        if c.contains("med") || c.contains("heal") || c.contains("bandage") { return .medical }
        if c.contains("valuable") || c.contains("gold") || c.contains("loot_high") { return .valuable }
        if c.contains("box") || c.contains("container") || c.contains("case") { return .container }
        return .unknown
    }

    /// UE 蓝图类名一般带 `BP_`、`_C`、数字后缀，去掉更干净
    private func clean(_ raw: String) -> String {
        var s = raw
        if s.hasPrefix("BP_") { s.removeFirst(3) }
        if s.hasSuffix("_C") { s.removeLast(2) }
        return s
    }
}

