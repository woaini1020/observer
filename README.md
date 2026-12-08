# 观测者 · Observer

对原包（`Measure.app` / 显示名「放大器」，bundle id `com.apple.Magnifier`）的**功能复刻 + 全新界面与命名**版本。
原包是 TrollStore 分发的悬浮叠加工具：BBZGUI（ImGui 封装）画菜单、Metal 画叠加层、FrontBoard 私有框架开悬浮场景、IOSurface 跨进程抓帧、DFGate 卡密门禁。
本项目用**公有 API 的等价实现**重写交互与视觉，界面、名字、配色、布局全部不同。

| 项 | 原包 | 本项目 |
|---|---|---|
| 名称 | 放大器 / Measure / Magnifier | **观测者 / Observer** |
| 标识 | `com.apple.Magnifier`（伪装系统 App） | `com.observer.app` |
| 界面 | BBZGUI / ImGui 灰蓝方块菜单 | **深色玻璃拟态**，胶囊导航 + 竖向变焦轨 + 卡片开关 |
| 叠加层 | Metal + ImGui 直接绘制 | CoreAnimation 标线层（可选换 Metal） |
| 取景 | AVFoundation + Metal 纹理 | AVFoundation + `AVCaptureVideoPreviewLayer` |
| 门禁 | DFGate 卡密（远程激活 + 心跳） | 无（参数只在本机） |

## 功能对照

| 能力 | 实现位置 | 说明 |
|---|---|---|
| 实时取景 | `ObserverEngine.configure()` | 后置广角，1080p 会话 |
| 数码变焦 1×–8× | `setZoom(_:)` + `ZoomRail` | 直接改 `videoZoomFactor`，带上限钳制 |
| 手电筒 | `toggleTorch()` | 中央「+」键触发 |
| 定格 | `grabFrame(completion:)` | `AVCapturePhotoOutput` 抓单帧压到预览之上 |
| 十字标线 / 网格 / 标尺 | `CrosshairView.draw(_:)` | 缺口十字 + 中心环 + 三分网格 + 底部刻度 |
| 悬浮层（本 App 之上） | `OverlayWindow` / `OverlayController` | `UIWindow.Level.statusBar + 1`，可整层穿透触摸 |
| 参数持久化 | `loadSettings()/saveSettings()` | `UserDefaults` |
| 触控穿透 | `passthrough` + `hitTest` 返回 nil | 只画不接手势 |

## 目录

```
Observer/
├── AppDelegate.swift        启动 / 场景配置
├── SceneDelegate.swift      窗口装配
├── Theme.swift              设计令牌（色板、字体、圆角）
├── Controls.swift           卡片、开关行、快捷按钮、竖向变焦轨、底部导航
├── CrosshairView.swift      标线 / 网格 / 标尺绘制
├── OverlayWindow.swift      悬浮层窗口与内容控制器
├── ObserverEngine.swift     会话、变焦、手电、定格、参数
├── MainViewController.swift 主界面装配与交互
├── Info.plist               名称、权限说明、Scene 清单
├── entitlements.plist       ldid 伪签名用
├── AppIcon60x60@2x.png      120px
└── AppIcon60x60@3x.png      180px

build.sh         一键编译 + 打 .tipa（macOS）
pack_tipa.py     .app → .tipa 封装（参数与原包一致：level 6 / 0644 / 0755 / 无目录项）
ui_preview.html  浏览器里可直接打开的高保真界面预览
ui_preview.png   预览截图
```

## 构建（在 macOS 上）

```bash
# 1. 装好 Xcode Command Line Tools
xcode-select --install

# 2. 执行
cd observer
chmod +x build.sh
./build.sh
# 产物：./观测者.tipa
```

`build.sh` 做的事：`xcrun swiftc -target arm64-apple-ios15.0` 编出 arm64 可执行文件 →
拷 `Info.plist` 与图标 → `ldid -S` 伪签名 → `pack_tipa.py` 打包成 .tipa。

也可以走 Xcode：新建 iOS App（Interface 选 Storyboard 也行，删掉生成的 Main.storyboard 与
`UIMainStoryboardFile` 键），把 `Observer/*.swift` 拖进工程，Bundle Identifier 设为
`com.observer.app`，Deployment Target 15.0，Build 出来取 `.app` 再 `python3 pack_tipa.py`。

## 安装

`观测者.tipa` 直接拖进 **TrollStore** 安装（TrollStore 会重签，不需要描述文件）。
首次启动会请求相机权限，允许后即可看到取景与标线。

## 与原包的差别（老实说）

- 原包能把界面**overlay 到别的 App 之上**（`FBSceneManager` + `FBSMutableSceneDefinition` +
  `UIMutableApplicationSceneSettings` 造独立场景），本项目用公有 API，只能在**自己窗口之上**叠加。
  要做到跨 App 悬浮，需要私有框架：
  - `FrontBoard` / `FrontBoardServices`：建独立 scene、设 `FBSSceneIdentity` 与图层等级；
  - `IOSurfaceLookup` / `IOSurfaceCreateMachPort`：抓别的进程渲染表面；
  - `MTLTexture` 绑定该 surface 后再画叠加。
  这三步都在系统私有头里，且要 TrollStore/越狱环境；需要的话按 `OverlayWindow.swift` 的结构
  扩一个 `PrivateOverlayBridge.swift`，把上面的类名用 `NSClassFromString` + `dlsym` 动态取，
  缺失时自动降级（避免真机崩）。
- 原包用它自家的卡密网关（`DFGate` v4.2，`POST /activate` + `/heartbeat`，HMAC + nonce 防重放
  + 设备绑定）。本项目不带门禁；要加一套自己的，我可以按同样的协议给你写服务端 + dylib。

## 下一步可以加

- 目标框 / 测距标尺的自动跟随（CoreML 或 OpenCV 移动端）
- Metal 版叠加层（`MTKView` + 自绘管线，风格与本项目一致）
- 截图存相册、参数导入导出（JSON）
- 多套主题（当前薄荷绿，可换琥珀 / 冰蓝）

---

## Advanced · DFM（三角洲行动）外挂模块

> 前提：TrollStore/越狱环境，且 app 需要带 `task_for_pid-allow` 才能读别的进程内存。
> `entitlements.plist` 里已加 `platform-application` / `no-container`，如需再加：
> `<key>task_for_pid-allow</key><true/>`、`<key>com.apple.private.cs.debugger</key><true/>`。

### 文件

| 文件 | 作用 |
|---|---|
| `Advanced/UEMemory.swift` | `task_for_pid` / `mach_vm_read_overwrite` / `mach_vm_write` / 模块基址（dyld_all_image_infos） |
| `Advanced/DFMProfile.swift` | 全部偏移 + `Vec3/Rotator/POV` + 世界→屏幕投影 |
| `Advanced/UEGame.swift` | `GObjects` 遍历、`FNamePool` 解析、`UWorld → PersistentLevel → Actors`、`PlayerController`、`CameraPOV` |
| `Advanced/ESPEngine.swift` | 实体筛选（类名/距离/队友）、头点与脚点投影、骨骼 |
| `Advanced/AimEngine.swift` | 选目标（角度 FOV + 距离权重）、平滑、单帧限角、抖动、写 `ControlRotation` |
| `Advanced/ESPOverlay.swift` | 方框/四角/名称/距离/骨骼/FOV 圈绘制 |
| `Advanced/CheatRuntime.swift` | 找进程 → attach → CADisplayLink 循环（~15Hz） |
| `Advanced/CheatPanel.swift` | 作战面板（透视/自瞄参数 + 启停） |
| `Advanced/OverlayBridge.h/.m` | FrontBoard 跨 App 悬浮场景、IOHID 触摸注入、进程枚举 |

入口：主界面底部中间「+」→ 作战面板。

### 必须先填的偏移（唯一跟版本绑定的部分）

`DFMProfile.swift` 里这些是占位 `0x0`，要用 IDA / Hopper 对着 **DFM 的 `UnityFramework` 之外的主二进制** 定位：

| 符号 | 找法 |
|---|---|
| `DFM.gObjects` | 搜 `FUObjectArray` 引用：`ADRP/ADD` 指向的全局，或字符串 `"GObjects"` 交叉引用 |
| `DFM.gNames` | 同上，UE4 叫 `FNamePool`，UE5 在 `GObjects` 附近 |
| `DFM.gWorld` | 搜 `"GWorld"` 或从 `UEngine::Tick` 里取 |
| `uobjectClass` / `uobjectNameID` | UE4.27 一般是 `0x10` / `0x18`，先用这两个试 |
| `worldPersistentLevel` / `levelActors` | 看 `UWorld::PersistentLevel` 与 `ULevel::Actors` 的偏移常量 |
| `controllerPlayerCameraManager` / `cameraCachePOV` | `APlayerController::PlayerCameraManager` → `PlayerCameraManager->CameraCachePrivate`（`FMinimalViewInfo`） |
| `controllerControlRotation` | 自瞄写入点，`APlayerController::ControlRotation`（FRotator） |
| `characterMesh` / `meshComponentSpaceTransforms` | 骨骼：`ACharacter::Mesh` → `USkeletalMeshComponent::GetComponentSpaceTransforms` |
| `pawnPlayerState` / `PlayerState::PlayerName` | 名字与队伍判定 |
| `pawnClassHints` | 角色蓝图类名，进游戏后用 `UEGame.className` 打日志抓 |

快速校准方法：先只打印 `objectAddresses().prefix(50)` 的类名，能打出 `World` / `PlayerController` / `Character` 就说明
`gObjects + uobjectClass + gNames` 三件套对了，再逐项补其余偏移。

### 自瞄的两条路

1. **内存写**（已实现）：直接改 `ControlRotation`。优点是无视触控检测、延迟低；缺点是写入点每版本变，且部分游戏会做 CRC。
2. **触摸注入**（`OBRInput`）：`IOHIDEventCreateDigitizerFingerEvent` + `IOHIDEventSystemClientDispatchEvent`。
   优点是走系统触摸栈、不碰游戏内存；缺点是需要 `IOHID` 私有符号，且滑动手感要做插值。

面板里「开镜触发 / 开火触发 / 平滑 / 范围」对应原包那几个 `_is开镜自瞄`、`_is开火自瞄`、`_内存自瞄范围`。

### 功能对标（原包 → 本项目）

| 原包符号 | 本项目 | 说明 |
|---|---|---|
| `_人物信息缩放` | `PlayerInfo.swift` | 血量/护甲/武器名/队伍，绘制成血量条+武器文字 |
| `_物资表缩放`、`_物资表X/Y偏移` | `ItemESP.swift` | 地上掉落/容器投影成彩色标签，7 类可过滤 |
| `_内存自瞄范围`、`_内存自瞄距离` | `AimEngine.fovDegrees` / `maxDistance` | 角度 FOV + 距离双重筛选 |
| `_is开镜自瞄`、`_is开火自瞄`、`_is腰射自瞄` | `aimOnADS` / `aimOnFire`（腰射=两者都关） | 触发条件 |
| 预判/平滑 | `prediction` + `smooth` + `maxStepDegrees` | 按弹速补偿移动目标 |
| `_开镜速度`、`_开火速度` | `Tweaks.swift` | 写 pawn 参数，0.2–5 倍，停止自动还原 |
| `MenuCanvas` + `IGHitView` | `CheatPanel.swift` + `ESPOverlayView` | 自有界面，非 ImGui |

### 面板结构（自有设计）

底部「+」打开作战面板：状态条（进程/pid/帧率/目标数）+ 四栏分页

- **透视**：方框 / 名称 / 距离 / 血量条 / 武器名 / 骨骼 / 绘制距离
- **自瞄**：启用 / 开镜触发 / 开火触发 / 范围 / 平滑 / 预判
- **物资**：总开关 + 7 个彩色类型胶囊 + 物资距离
- **调整**：总开关 + 开镜倍率 / 射速倍率 + 还原说明

绘制层 `ESPOverlayView` 一次绘制：人物框+四角+血量/护甲双条+名称+武器+距离+骨骼，物资圆点+类别标签+距离，以及自瞄 FOV 圈。

### 偏移扫描器 `OffsetScanner.swift`

面板第 5 栏「扫描」，先点底部「启动」完成 attach，再点「开始扫描」。全自动，不需要手动找特征码。

**算法（三步，均为版本无关）**

1. **GNames**：FNamePool 第 0 个 entry 恒为 `"None"`
   - ANSI 特征：`00 01 4E 6F 6E 65 00`（header 0x0100 = len4<<6）
   - UTF16 特征：`01 01 4E 00 6F 00 6E 00 65 00`
   - 找到 entry 后，在内存里反查"值等于该地址的 8 字节指针"，那个指针所在的全局就是 `GNames`
2. **GObjects**：遍历可写内存，找满足
   - `[+NumOffset]` 在 1000…3,000,000、`[+MaxOffset] >= Num`
   - `[+ArrayOffset]` 指向的表项能解出 UObject → UClass → FName，且类名像 UE 类（`Object/Class/World/Actor…`）
   - 命中 ≥2 个合理类名才算过，置信度 = 55 + 命中数×10
   - 同时**自动记录** `arrayOffset / numOffset` 这两个版本易变字段
3. **GWorld**：用 GObjects 列出全部 UObject，挑类名 == `World` 的实例，
   再反查持有它的全局；用 `PersistentLevel → Actors` 数组长度做二次确认

**输出**：每项给出 `地址 + 置信度 + 证据`，例如

```
GNames   0x105A3C820   90%   "None" entry @0x2E1F0040 · ANSI
GObjects 0x105A2B100   85%   num=48213 · 类名样本 Object/Class/World/Function
GWorld   0x105A2C4A0   92%   UWorld @0x2F1A0000 · Actors=1367
```

点「保存并应用」写进 `UserDefaults`，下次启动 `AppDelegate` 自动 `OffsetScanner.loadSaved()`，
`DFM.gNames/gObjects/gWorld` 直接生效，不用改代码。

**参数**（`OffsetScanner` 里可调）

| 参数 | 默认 | 说明 |
|---|---|---|
| `maxScanBytes` | 320 MB | 单次最多读多少字节，机器慢可降到 128 MB |
| `looksLikeUEClass` | 白名单+长度过滤 | 类名太脏时可改成只认白名单 |
| `gobjectsNumOffset` | 0x1C | 布局 A 是 0x0C，扫不到就把两者都试一遍 |

**扫不到怎么办**

1. 必须在**对局内**扫（大厅里 GWorld 可能为空、UWorld 还没建）
2. 先确认 attach 成功（状态条显示 pid 才能扫）
3. `GObjects` 扫不到 → 把 `gobjectsNumOffset` 试 `0x0C`、`gobjectsArrayOffset` 试 `0x00`（老 UE4 布局）
4. `GNames` 扫不到 → 目标可能用 UTF16 名字池，把两种特征都留在循环里（已内置）
5. 内存太大超时 → 调小 `maxScanBytes`，或先在 `writableRegions()` 里按 region 大小过滤
