import Foundation
import CoreGraphics

// MARK: - 基础数学

struct Vec3 {
    var x: Double = 0
    var y: Double = 0
    var z: Double = 0

    static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
    static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
    static func * (a: Vec3, s: Double) -> Vec3 { Vec3(x: a.x * s, y: a.y * s, z: a.z * s) }
    func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }
    var length: Double { (x * x + y * y + z * z).squareRoot() }
    func distance(to o: Vec3) -> Double { (self - o).length }
}

struct Rotator {
    var pitch: Double = 0
    var yaw: Double = 0
    var roll: Double = 0
}

struct POV {
    var location = Vec3()
    var rotation = Rotator()
    var fov: Double = 90
}

// MARK: - DFM（三角洲行动 · UE）内存布局

enum DFM {

    /// UE5 用 double 存 FVector / FRotator；UE4 用 float。DFM 当前版本按 float 处理。
    static let doublePrecision = false

    // MARK: 全局
    /// GObjects（FUObjectArray）—— 需按版本重新定位
    static var gObjects: UInt64 = 0x0
    /// GNames（FNamePool）
    static var gNames: UInt64 = 0x0
    /// GWorld（UWorld*）
    static var gWorld: UInt64 = 0x0

    // MARK: UObject 容器布局（不同 UE 版本不同，扫描器会一并校准）
    static var gobjectsArrayOffset: UInt64 = 0x10   // TUObjectArray 内 Objects 指针偏移
    static var gobjectsMaxOffset: UInt64 = 0x18     // MaxElements
    static var gobjectsNumOffset: UInt64 = 0x1C     // NumElements
    static var gobjectsItemSize: UInt64 = 0x18      // UObjectItem 大小

    // MARK: UObject
    static var uobjectClass: UInt64 = 0x10      // UClass*
    static var uobjectNameID: UInt64 = 0x18     // FName(index)
    static var uobjectOuter: UInt64 = 0x20

    // MARK: UWorld / ULevel
    static var worldPersistentLevel: UInt64 = 0x30
    static var worldGameInstance: UInt64 = 0x1A8
    static var levelActors: UInt64 = 0xA0       // TArray<AActor*>

    // MARK: AActor
    static var actorRootComponent: UInt64 = 0x1B0
    static var actorOwner: UInt64 = 0x158

    // MARK: USceneComponent
    static var componentRelativeLocation: UInt64 = 0x11C

    // MARK: ACharacter / APawn
    static var pawnPlayerState: UInt64 = 0x248
    static var characterMesh: UInt64 = 0x280

    // MARK: USkeletalMeshComponent → 骨骼
    static var meshComponentSpaceTransforms: UInt64 = 0x5C0

    // MARK: APlayerState
    static var playerStateName: UInt64 = 0x328

    // MARK: APlayerController
    static var controllerPlayerCameraManager: UInt64 = 0x2C8
    static var controllerControlRotation: UInt64 = 0x2E0   // 内存自瞄写入点
    static var controllerAcknowledgedPawn: UInt64 = 0x2A0

    // MARK: APlayerCameraManager
    static var cameraCachePOV: UInt64 = 0x1A0              // FMinimalViewInfo

    // MARK: 人物信息（血量/护甲/武器）
    static var characterHealthComponent: UInt64 = 0x300    // UHealthComponent*
    static var healthCurrent: UInt64 = 0x1B0               // float
    static var healthMax: UInt64 = 0x1B4                   // float
    static var characterArmor: UInt64 = 0x31C              // float
    static var characterWeapon: UInt64 = 0x2F0             // UObject* → FName

    // MARK: 速度
    static var componentVelocity: UInt64 = 0x148           // FVector

    // MARK: 调整项（开镜/射速）
    static var pawnADSMultiplier: UInt64 = 0x4A8           // float，开镜时间倍率
    static var pawnFireRateScale: UInt64 = 0x4AC           // float，射击间隔倍率

    // MARK: 物资表
    static let itemClassHints = ["Pickup", "Loot", "Item", "Box", "Container",
                                 "Ammo", "Weapon", "Armor", "Med", "Attach"]
    static let itemMaxDistance: Double = 120

    // MARK: 类名过滤（按 DFM 实际 BP 名改）
    static let pawnClassHints = ["Character", "Pawn", "PlayerChar", "Hero"]
    static let ignoreClassHints = ["Spectator", "DefaultPawn", "AIController"]
}

// MARK: - 解析工具

enum UERead {

    static func vec(_ data: Data, at off: Int) -> Vec3 {
        if DFM.doublePrecision {
            let x = data.double(at: off), y = data.double(at: off + 8), z = data.double(at: off + 16)
            return Vec3(x: x, y: y, z: z)
        } else {
            let x = data.float(at: off), y = data.float(at: off + 4), z = data.float(at: off + 8)
            return Vec3(x: Double(x), y: Double(y), z: Double(z))
        }
    }

    static func rotator(_ data: Data, at off: Int) -> Rotator {
        if DFM.doublePrecision {
            return Rotator(pitch: data.double(at: off), yaw: data.double(at: off + 8), roll: data.double(at: off + 16))
        } else {
            return Rotator(pitch: Double(data.float(at: off)),
                           yaw: Double(data.float(at: off + 4)),
                           roll: Double(data.float(at: off + 8)))
        }
    }

    static func pov(_ data: Data, at off: Int) -> POV {
        let step = DFM.doublePrecision ? 8 : 4
        var p = POV()
        p.location = vec(data, at: off)
        p.rotation = rotator(data, at: off + step * 3)
        p.fov = Double(data.float(at: off + step * 6))
        if p.fov <= 1 { p.fov = 90 }
        return p
    }

    /// TArray：{ T* data; int count; int max }
    static func tarray(_ data: Data, at off: Int) -> (ptr: UInt64, count: Int) {
        let ptr = data.uint64(at: off)
        let count = Int(data.int32(at: off + 8))
        return (ptr, count)
    }
}

// MARK: - 世界坐标 → 屏幕坐标

enum Projection {

    static func screenPoint(world: Vec3, pov: POV, screen: CGSize) -> CGPoint? {
        let d = world - pov.location
        let pitch = pov.rotation.pitch * .pi / 180
        let yaw = pov.rotation.yaw * .pi / 180

        let forward = Vec3(x: cos(pitch) * cos(yaw), y: cos(pitch) * sin(yaw), z: sin(pitch))
        let right = Vec3(x: -sin(yaw), y: cos(yaw), z: 0)
        let up = Vec3(x: -sin(pitch) * cos(yaw), y: -sin(pitch) * sin(yaw), z: cos(pitch))

        let camX = d.dot(right)
        let camY = d.dot(up)
        let camZ = d.dot(forward)
        guard camZ > 0.5 else { return nil }

        let f = Double(screen.height) / (2 * tan(pov.fov * .pi / 360))
        let sx = Double(screen.width) / 2 + (camX / camZ) * f
        let sy = Double(screen.height) / 2 - (camY / camZ) * f
        guard sx.isFinite, sy.isFinite else { return nil }
        return CGPoint(x: sx, y: sy)
    }
}

// MARK: - Data 取值

extension Data {
    func uint64(at o: Int) -> UInt64 {
        guard o + 8 <= count else { return 0 }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt64.self) }
    }
    func uint32(at o: Int) -> UInt32 {
        guard o + 4 <= count else { return 0 }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt32.self) }
    }
    func uint16(at o: Int) -> UInt16 {
        guard o + 2 <= count else { return 0 }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: UInt16.self) }
    }
    func int32(at o: Int) -> Int32 {
        guard o + 4 <= count else { return 0 }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: Int32.self) }
    }
    func float(at o: Int) -> Float {
        guard o + 4 <= count else { return 0 }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: Float.self) }
    }
    func double(at o: Int) -> Double {
        guard o + 8 <= count else { return 0 }
        return withUnsafeBytes { $0.loadUnaligned(fromByteOffset: o, as: Double.self) }
    }
}

