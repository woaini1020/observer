# 调试手册（DFM 辅助）

目标：从「装上去」到「屏幕上有框、自瞄能跟」，一共 9 关。每关都有**明确的通过标准**和**失败改哪里**。

---

## 第 0 关 · 前置（一次性）

| 项 | 做法 | 验证 |
|---|---|---|
| 出包 | `cd observer && ./build.sh` → `Observer.tipa` | 文件能拖进 TrollStore |
| 装 | TrollStore → Install | 桌面出现「观测者」 |
| 权限 | 签名必须带 `task_for_pid-allow` | 终端 `ldid -e Observer.app/Observer \| grep task_for_pid` |
| 目标 | 打开 DFM，**进到对局里** | 大厅里 GWorld 可能是空，后 4 关都过不了 |

`entitlements.plist` 里已给 `platform-application` / `no-container`，再补两行更稳：

```xml
<key>task_for_pid-allow</key><true/>
<key>com.apple.private.cs.debugger</key><true/>
```

---

## 第 1 关 · attach

**操作**：Observer 主界面 → 底部「+」→ 作战面板 → 底部「启动」

**通过标准**：状态条显示 `已连接 com.tencent.tmgp.dfm · pid 1234`

**失败对照**
| 提示 | 原因 | 改 |
|---|---|---|
| 未找到目标进程 | bundle id 不对 | 调试页日志里会打印 `runningApps`，或改 `CheatRuntime.targetBundleID` |
| attach 失败 | 缺 entitlement / 目标有硬化 | 重新 ldid 签名；确认 TrollStore 安装时保留了 entitlements |

---

## 第 2 关 · GNames

**操作**：面板 →「扫描」→「开始扫描」

**通过标准**：`GNames  0x……  90%  "None" entry @0x…… · ANSI`

**失败**
- 一行都没有 → 把 `OffsetScanner.findGNamesEntry()` 里两种特征都留（已内置），或先用 IDA 在 DFM 二进制里搜字符串 `None` 确认名字池编码
- 有 entry 但反查不到全局 → 说明名字池不在可写段，把 `writableRegions()` 改成也扫可读段

---

## 第 3 关 · GObjects

**操作**：同一次扫描，看第二行

**通过标准**：`GObjects 0x……  ≥75%  num=48000 · 类名样本 Object/Class/World/…`

**失败**
- 扫不到 → 布局换一套再试：`gobjectsArrayOffset=0x00`、`gobjectsNumOffset=0x0C`（老 UE4）
- 置信度只有 55 → 类名解出来是乱的，说明 GNames 虽然找到但 `uobjectNameID` 偏移不对，先调 `DFM.uobjectNameID`（0x18 / 0x1C 两个常见值）

---

## 第 4 关 · GWorld / Actors

**操作**：点「保存并应用」→ 面板底部「停止」再「启动」→「调试」页 →「自检」

**通过标准**：`✅ GWorld/Actors — Actors = 1367`

**失败**
- `gWorld 指针为空` → 还在大厅，进对局
- `PersistentLevel 读取失败` → `DFM.worldPersistentLevel` 偏移错，试 0x28 / 0x30 / 0x38

---

## 第 5 关 · CameraPOV

**通过标准**：`✅ CameraPOV — loc(…, …, …) rot(…, …) fov 90`

**关键动作**：一边自检一边**转动视角**，`rot` 的两个数必须跟着变 —— 变了说明偏移对，不变说明读错位置。

**失败**：`localController 未找到` → 调 `worldGameInstance`（0x1A8 常见）与 `LocalPlayers`（0x38）→ `PlayerController`（0x30）这几跳。

---

## 第 6 关 · 实体筛选

**通过标准**：`✅ 实体筛选 — 角色类 12 个 · BP_PlayerCharacter_C / …`

**失败**
- `角色类 0 个`：把日志里打印的类名**加进** `DFM.pawnClassHints`
- 角色在 `Actors` 里但类名不带 `Character`：可能叫 `BP_Soldier_C` 之类，按实际加

---

## 第 7 关 · 出框

**操作**：透视页打开「人物方框」

**通过标准**：远处敌人身上出现方框，移动时跟随

**失败**
| 现象 | 原因 | 改 |
|---|---|---|
| 有框但飘 / 偏移 | 头高估算 +68 不对 | 改 `ESPTarget.head` 的 Z 偏移 |
| 框不跟人（原地不动） | 读的是 `RelativeLocation`，可能带父级变换 | 改读 `ComponentToWorld.Translation`（`componentToWorld` 偏移 +0x1D0） |
| 全屏乱框 | 实体列表里混进非角色 | 收窄 `pawnClassHints` / 加 `ignoreClassHints` |

---

## 第 8 关 · 血量 / 武器

**通过标准**：框左侧有血条、上方有武器名

**失败**：血条不显示 → `characterHealthComponent` / `healthCurrent` / `healthMax` 三个偏移都不对，用 GObjects 找 `HealthComponent` 实例反推字段更稳（见下）。

---

## 第 9 关 · 自瞄

**操作**：自瞄页打开「自瞄」，范围调到 60°

**通过标准**：准星被拉到目标身上

**失败**
| 现象 | 原因 | 改 |
|---|---|---|
| 完全不动 | ControlRotation 偏移错 | 调 `controllerControlRotation`（0x2E0 / 0x2F0 / 0x300 常见） |
| 报写失败 | 页不可写 | 写之前先 `proc.makeWritable(...)`（已提供） |
| 数值在变但视角不转 | 游戏每帧用输入覆盖 | 改 IOHID 注入路线（`OBRInput`）或写 PlayerState 里的旋转 |
| 抖动/回弹 | 平滑太小、限速太大 | 平滑 0.35→0.5，`maxStepDegrees` 25→15 |

---

## 日志怎么取

1. 调试页点「日志路径」，弹窗里显示 `Documents/observer.log`
2. 手机「文件」App → 我的 iPhone → **观测者** → `observer.log`
3. 或者用爱思助手 / iMazing 直接导 `App 容器/Documents/observer.log`
4. 自检结果同时写进日志，每次一行 `✅/❌`

---

## 用 GObjects 反推偏移（比手找快）

拿到 GObjects 之后，面板「扫描」页其实还有下半场：按类名找实例，再读它的字段。

```swift
// 伪代码：找 PlayerController 实例
let objs = UEGame(proc: proc).objectAddresses()
let pcs = objs.filter { game.className(of: $0) == "PlayerController" }
// 拿第一个实例，把它的字段按 8 字节步进读出来，和 CameraPOV/ControlRotation 对得上就是真偏移
```

人物信息同理：找 `HealthComponent` / `Character` 实例，把 `0x000…0x600` 每 4 字节 dump 一遍，
血量一般是 0–200 之间的 float，护甲同理，命中率极高。

---

## 一页速查

| 自检行 | 挂了先改 |
|---|---|
| attach | entitlements / bundleID |
| GNames | 特征编码（ANSI↔UTF16） |
| GObjects | arrayOffset / numOffset / uobjectNameID |
| 类名解析 | uobjectClass 0x10↔0x08 |
| GWorld/Actors | worldPersistentLevel / levelActors |
| CameraPOV | GameInstance→LocalPlayer→Controller 三跳 |
| 实体筛选 | pawnClassHints |
| 世界→屏幕 | FOV 单位（度）/ 旋转轴系 |
| ControlRotation | 偏移 + 写保护 |
