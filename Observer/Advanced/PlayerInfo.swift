import Foundation

/// 人物信息：血量 / 护甲 / 当前武器
struct PlayerStatus {
    var hp: Double = 0
    var maxHp: Double = 100
    var armor: Double = 0
    var weapon: String = ""
    var team: Int32 = -1

    var hpRatio: Double {
        guard maxHp > 0 else { return 0 }
        return max(0, min(1, hp / maxHp))
    }
}

enum PlayerInfo {

    static func read(proc: RemoteProcess, actor: UInt64, game: UEGame) -> PlayerStatus {
        var st = PlayerStatus()

        // 血量：ACharacter::HealthComponent → Current/Max
        if let comp = proc.read(actor + DFM.characterHealthComponent, size: 8)?.uint64(at: 0), comp != 0 {
            if let cur = proc.read(comp + DFM.healthCurrent, size: 4) {
                st.hp = Double(cur.float(at: 0))
            }
            if let mx = proc.read(comp + DFM.healthMax, size: 4) {
                let v = Double(mx.float(at: 0))
                if v > 1 { st.maxHp = v }
            }
        }

        // 护甲
        if let a = proc.read(actor + DFM.characterArmor, size: 4) {
            st.armor = Double(a.float(at: 0))
        }

        // 武器名：UObject* → FName
        if let wpn = proc.read(actor + DFM.characterWeapon, size: 8)?.uint64(at: 0), wpn != 0,
           let name = game.nameObject(of: wpn), !name.isEmpty {
            st.weapon = name
        }

        // 队伍
        if let ps = proc.read(actor + DFM.pawnPlayerState, size: 8)?.uint64(at: 0), ps != 0,
           let team = proc.read(ps + 0x33C, size: 4)?.int32(at: 0) {
            st.team = team
        }

        return st
    }
}
