import Foundation
import CoreGraphics

/// 一个可绘制目标
struct ESPTarget {
    let address: UInt64
    var name: String = ""
    var distance: Double = 0
    var root = Vec3()
    var head = Vec3()
    var velocity = Vec3()
    var status = PlayerStatus()
    var headPoint: CGPoint = .zero
    var footPoint: CGPoint = .zero
    var bones: [CGPoint] = []
}

struct ESPSnapshot {
    var players: [ESPTarget] = []
    var items: [WorldItem] = []
    var pov: POV?
    var localPawn: UInt64 = 0
    var localTeam: Int32 = -1
}

/// 透视主循环：读实体表 → 投影 → 交给绘制层
final class ESPEngine {

    private let game: UEGame
    private let proc: RemoteProcess

    var maxDistance: Double = 400
    var skipTeammates = true
    var boneEnabled = false
    var infoEnabled = true
    let itemESP: ItemESP

    private(set) var lastPOV: POV?
    private(set) var lastSnapshot = ESPSnapshot()
    private(set) var localPawn: UInt64 = 0
    private(set) var localTeam: Int32 = -1
    private(set) var controllerAddress: UInt64 = 0

    init(proc: RemoteProcess) {
        self.proc = proc
        self.game = UEGame(proc: proc)
        self.itemESP = ItemESP(proc: proc, game: game)
    }

    // MARK: - 主循环

    func tick(screen: CGSize) -> ESPSnapshot {
        var snap = ESPSnapshot()
        guard proc.attached else { return snap }
        guard let controller = game.localController() else { return snap }
        controllerAddress = controller
        guard let pov = game.cameraPOV(controller: controller) else { return snap }

        lastPOV = pov
        snap.pov = pov

        if let pawn = proc.read(controller + DFM.controllerAcknowledgedPawn, size: 8)?.uint64(at: 0) {
            localPawn = pawn
            snap.localPawn = pawn
            // 队伍：本地 pawn 的 PlayerState
            if let ps = proc.read(pawn + DFM.pawnPlayerState, size: 8)?.uint64(at: 0), ps != 0,
               let team = proc.read(ps + 0x33C, size: 4)?.int32(at: 0) {
                localTeam = team
                snap.localTeam = team
            }
        }

        var players: [ESPTarget] = []
        for actor in game.actors() {
            guard actor != localPawn else { continue }
            guard let cls = game.className(of: actor) else { continue }
            guard DFM.pawnClassHints.contains(where: { cls.contains($0) }) else { continue }
            if DFM.ignoreClassHints.contains(where: { cls.contains($0) }) { continue }

            let status = infoEnabled ? PlayerInfo.read(proc: proc, actor: actor, game: game) : PlayerStatus()
            if skipTeammates, localTeam >= 0, status.team == localTeam { continue }

            guard let root = game.actorLocation(actor) else { continue }
            let distance = root.distance(to: pov.location)
            guard distance > 0.5, distance <= maxDistance else { continue }

            var target = ESPTarget(address: actor, name: game.actorName(actor), distance: distance,
                                   root: root, status: status)
            target.head = Vec3(x: root.x, y: root.y, z: root.z + 68)
            target.velocity = readVelocity(actor)

            guard let headPt = Projection.screenPoint(world: target.head, pov: pov, screen: screen),
                  let footPt = Projection.screenPoint(world: root, pov: pov, screen: screen) else { continue }
            target.headPoint = headPt
            target.footPoint = footPt

            if boneEnabled {
                target.bones = skeleton(of: actor, pov: pov, screen: screen)
            }
            players.append(target)
        }

        players.sort { $0.distance > $1.distance }
        snap.players = players
        snap.items = itemESP.tick(pov: pov, screen: screen)
        lastSnapshot = snap
        return snap
    }

    // MARK: - 速度（预判用）

    private func readVelocity(_ actor: UInt64) -> Vec3 {
        guard let comp = proc.read(actor + DFM.actorRootComponent, size: 8)?.uint64(at: 0), comp != 0 else {
            return Vec3()
        }
        let size = DFM.doublePrecision ? 24 : 12
        guard let data = proc.read(comp + DFM.componentVelocity, size: size) else { return Vec3() }
        return UERead.vec(data, at: 0)
    }

    // MARK: - 骨骼

    private let boneOffsets: [Int] = [6, 5, 4, 2, 1, 0]

    private func skeleton(of actor: UInt64, pov: POV, screen: CGSize) -> [CGPoint] {
        guard let mesh = proc.read(actor + DFM.characterMesh, size: 8)?.uint64(at: 0), mesh != 0 else { return [] }
        guard let arrData = proc.read(mesh + DFM.meshComponentSpaceTransforms, size: 16) else { return [] }
        let (ptr, count) = UERead.tarray(arrData, at: 0)
        guard ptr != 0, count > 32 else { return [] }

        let stride = DFM.doublePrecision ? 32 : 20
        guard let raw = proc.read(ptr, size: min(count, 200) * stride) else { return [] }
        guard let meshToWorld = proc.read(mesh + 0x1D0, size: 0x40) else { return [] }

        var points: [CGPoint] = []
        for bone in boneOffsets {
            let off = bone * stride
            let local = UERead.vec(raw, at: off + 0x10)
            let world = transform(local, by: meshToWorld)
            if let p = Projection.screenPoint(world: world, pov: pov, screen: screen) {
                points.append(p)
            }
        }
        return points
    }

    private func transform(_ v: Vec3, by matrix: Data) -> Vec3 {
        let m = (0..<16).map { matrix.float(at: $0 * 4) }
        let x = Double(m[0]) * v.x + Double(m[4]) * v.y + Double(m[8]) * v.z + Double(m[12])
        let y = Double(m[1]) * v.x + Double(m[5]) * v.y + Double(m[9]) * v.z + Double(m[13])
        let z = Double(m[2]) * v.x + Double(m[6]) * v.y + Double(m[10]) * v.z + Double(m[14])
        return Vec3(x: x, y: y, z: z)
    }
}
