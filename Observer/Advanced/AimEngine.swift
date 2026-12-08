import Foundation
import CoreGraphics

/// 自瞄：选目标 → 算角度（可选预判）→ 平滑写入 ControlRotation
final class AimEngine {

    private let proc: RemoteProcess

    var enabled = false
    var aimOnADS = true
    var aimOnFire = true
    var fovDegrees: Double = 35
    var maxDistance: Double = 300
    var smooth: Double = 0.35
    var aimAtHead = true
    var maxStepDegrees: Double = 25
    var jitter: Double = 0.15

    /// 预判：0 = 打实体位置，1 = 完全按弹速提前量
    var prediction: Double = 0
    /// 弹速（cm/s，UE 单位）。步枪约 60000，狙击更高
    var projectileSpeed: Double = 60000

    private(set) var lockedTarget: ESPTarget?

    init(proc: RemoteProcess) {
        self.proc = proc
    }

    // MARK: - 主循环

    @discardableResult
    func update(snapshot: ESPSnapshot, pov: POV, controller: UInt64) -> ESPTarget? {
        guard enabled, !snapshot.players.isEmpty else {
            lockedTarget = nil
            return nil
        }
        guard let best = pick(players: snapshot.players, pov: pov) else {
            lockedTarget = nil
            return nil
        }
        lockedTarget = best

        var aimPoint = Vec3(x: best.root.x, y: best.root.y,
                            z: best.root.z + (aimAtHead ? 68 : 45))

        if prediction > 0, projectileSpeed > 0 {
            let dist = (aimPoint - pov.location).length
            let travel = dist / projectileSpeed            // 秒
            let lead = best.velocity * (travel * prediction)
            aimPoint = aimPoint + lead
        }

        let desired = angle(from: pov.location, to: aimPoint)
        step(controller: controller, current: pov.rotation, desired: desired)
        return best
    }

    // MARK: - 选目标

    private func pick(players: [ESPTarget], pov: POV) -> ESPTarget? {
        let forward = forwardVector(pov.rotation)
        var best: ESPTarget?
        var bestScore = Double.greatestFiniteMagnitude

        for t in players {
            guard t.distance <= maxDistance else { continue }
            let point = Vec3(x: t.root.x, y: t.root.y, z: t.root.z + (aimAtHead ? 68 : 45))
            let dir = point - pov.location
            let len = dir.length
            guard len > 0.1 else { continue }
            let unit = dir * (1.0 / len)
            let cosAngle = unit.dot(forward)
            guard cosAngle > 0 else { continue }
            let angle = acos(max(-1, min(1, cosAngle))) * 180 / .pi
            guard angle <= fovDegrees else { continue }

            let score = angle + t.distance / maxDistance * 2.0
            if score < bestScore {
                bestScore = score
                best = t
            }
        }
        return best
    }

    private func forwardVector(_ r: Rotator) -> Vec3 {
        let p = r.pitch * .pi / 180
        let y = r.yaw * .pi / 180
        return Vec3(x: cos(p) * cos(y), y: cos(p) * sin(y), z: sin(p))
    }

    private func angle(from origin: Vec3, to target: Vec3) -> Rotator {
        let d = target - origin
        let horiz = (d.x * d.x + d.y * d.y).squareRoot()
        let yaw = atan2(d.y, d.x) * 180 / .pi
        let pitch = atan2(d.z, horiz) * 180 / .pi
        return Rotator(pitch: pitch, yaw: yaw, roll: 0)
    }

    // MARK: - 平滑与写入

    private func step(controller: UInt64, current: Rotator, desired: Rotator) {
        var deltaPitch = desired.pitch - current.pitch
        var deltaYaw = shortestAngle(desired.yaw - current.yaw)

        deltaPitch = clamp(deltaPitch, -maxStepDegrees, maxStepDegrees)
        deltaYaw = clamp(deltaYaw, -maxStepDegrees, maxStepDegrees)

        let factor = clamp(1.0 - smooth, 0.02, 1.0)
        var nextPitch = current.pitch + deltaPitch * factor
        var nextYaw = current.yaw + deltaYaw * factor

        if jitter > 0 {
            nextPitch += Double.random(in: -jitter...jitter)
            nextYaw += Double.random(in: -jitter...jitter)
        }
        nextPitch = clamp(nextPitch, -89.0, 89.0)

        writeRotation(controller: controller, pitch: Float(nextPitch), yaw: Float(nextYaw), roll: 0)
    }

    private func writeRotation(controller: UInt64, pitch: Float, yaw: Float, roll: Float) {
        if DFM.doublePrecision {
            var p = Double(pitch), y = Double(yaw), r = Double(roll)
            _ = proc.write(controller + DFM.controllerControlRotation, data: Data(bytes: &p, count: 8))
            _ = proc.write(controller + DFM.controllerControlRotation + 8, data: Data(bytes: &y, count: 8))
            _ = proc.write(controller + DFM.controllerControlRotation + 16, data: Data(bytes: &r, count: 8))
        } else {
            var p = pitch, y = yaw, r = roll
            _ = proc.write(controller + DFM.controllerControlRotation, data: Data(bytes: &p, count: 4))
            _ = proc.write(controller + DFM.controllerControlRotation + 4, data: Data(bytes: &y, count: 4))
            _ = proc.write(controller + DFM.controllerControlRotation + 8, data: Data(bytes: &r, count: 4))
        }
    }

    private func shortestAngle(_ d: Double) -> Double {
        var v = d.truncatingRemainder(dividingBy: 360)
        if v > 180 { v -= 360 }
        if v < -180 { v += 360 }
        return v
    }

    private func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(v, lo), hi)
    }
}
