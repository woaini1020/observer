# 怎么出包

> **Windows 上没有 Xcode，编不了 iOS 二进制** —— 这不是命令写错，是工具链不存在（`swiftc`/iOS SDK 只有 macOS 才有）。
> 你看到 `系统找不到指定的路径` 还叠了两个问题：目录不对 + 没有 bash。

## 操作不了？先跑诊断（一条命令出结论）

双击 `env_check.cmd`，它会把结果打印出来并写进 `env_report.txt`：

- `[ok] git / gh / winget` —— 工具齐不齐
- `[net] github.com:443 reachable / TIMEOUT` —— **这条决定走哪条路**
- 末尾会给一句 verdict

按 verdict 走：

| verdict | 走哪条 |
|---|---|
| `GitHub OK` | `build_in_cloud.cmd` |
| `GitHub blocked, Azure DevOps OK` | `azure-pipelines.yml`（见下） |
| `Both blocked` | 借 Mac（`MAC_三条命令.txt`），或挂代理后重试 |

### 路线 C2 · Azure DevOps（GitHub 不通时的替代，国内一般能连）

1. `https://dev.azure.com` 注册免费账号（微软账号即可）
2. New project → Pipelines → New pipeline → **Azure Repos Git** → 新建空仓库后
   把 `observer` 里的文件全部 push（或网页上传）
3. 选 **Existing Azure Pipelines YAML file** → 指定 `azure-pipelines.yml`
4. Run → 约 3 分钟 → 该次运行页面右上 **Artifacts → Observer-tipa** 下载

### 路线 B0 · 借一台 Mac（最省事，3 条命令）

见 `MAC_三条命令.txt`：`xcode-select --install` → `cd observer` → `./build.sh`。
编完把 `Observer.tipa` 传手机装即可。之后调偏移全在手机面板里做，**不用再编译**。
## 三条路，按你手上有什么选

| 你现在有 | 走哪条 | 耗时 |
|---|---|---|
| 只有 Windows | **路线 C：GitHub Actions 云 macOS**（双击 `build_in_cloud.cmd`） | 5 分钟 |
| 有 Mac / 能借到 | 路线 B：`./build.sh` | 2 分钟 |
| 只想改现有包（不编译） | 路线 A：`pack_tipa.py` / `mod_tipa.py` | 30 秒 |

---

## 路线 C · 只有 Windows（推荐）

**方式 1：双击**

```
observer\build_in_cloud.cmd
```

脚本会自动：装 Git / GitHub CLI（没有的话）→ 初始化仓库 → 浏览器登录 GitHub → 建私有仓库并推送 →
打开 Actions 页面。等 3 分钟，在 **Artifacts** 里下 `Observer-tipa`。

**方式 2：纯网页，不装任何东西**

1. 把 `observer` 文件夹压成 zip，解压到本地
2. GitHub 网页 → New repository（Private）→ **uploading an existing file** → 把 `observer` 里的
   所有文件（含 `.github` 目录）拖进去 → Commit
3. 点 **Actions** → `build-tipa` → 等它跑完 → 下载 Artifacts

> 注意：`.github/workflows/build-tipa.yml` 必须一起上传，否则不会触发编译。

---

## 现在这条命令为什么失败

```cmd
C:\Users\a2450>cd observer && ./build.sh
系统找不到指定的路径。
```

三层原因：

1. `observer` 不在 `C:\Users\a2450`，实际在
   `C:\Users\a2450\Documents\deepseek-harness\default-workspace\tipa\observer`
2. Windows 的 `cmd` 不支持 `&&` 后面的 `./xxx.sh`（`./` 是 unix 写法，cmd 里用 `.\`）
3. 就算路径对了，也没有 `bash`、没有 `swiftc`、没有 iPhoneOS SDK —— **编译这一步在 Windows 上不存在**

真正的 macOS 命令是：

```bash
cd ~/observer && chmod +x build.sh && ./build.sh    # 在 Mac 上
```


一句话：**出包 = 先拿到 `.app`，再塞进 `Payload/` 压成 zip 改名 `.tipa`。**
第二步在 Windows 上就能做（脚本已测）；第一步要编 arm64 iOS 二进制，必须有 macOS 工具链。

---

## 路线 0 · 不用编译（Windows 就能出包，最快）

适用于：已有别人编好的 `.app` / `.ipa` / `.tipa`，只想换名、换图标、换字体、加文件、重新封装。

```powershell
# 1) 换皮（名称/版本/图标/字体/门禁文案，可选）
python mod_tipa.py --src 原包.tipa --out 换皮.tipa `
    --name "新名字" --version 9.9.9 --build 999 `
    --portrait --hide-status-bar --icon-dir .\icons  --font C:\Windows\Fonts\simhei.ttf

# 2) 或纯重封（.app 目录 / .ipa / .tipa 三种输入都行）
python observer\pack_tipa.py --app  build\Foo.app        --out Foo.tipa
python observer\pack_tipa.py --ipa  some.ipa             --out some.tipa
python observer\pack_tipa.py --ipa  原包.tipa            --out 原包_重封.tipa --stamp 2026-11-17T02:43:36
```

实测：用 `--ipa` 重封原包并固定时间戳，产物与原文件 **SHA-256 完全相同**（`b0e7f7e0…`）。
管道只做解压→重压，不改字节内容，所以能复现。

---

## 路线 1 · macOS 本地编译（正规路线）

```bash
xcode-select --install          # 只需一次
cd observer
chmod +x build.sh
./build.sh                      # → observer/Observer.tipa
```

`build.sh` 内部四步：

1. `xcrun -sdk iphoneos swiftc -target arm64-apple-ios15.0 -O` 编出 `Observer.app/Observer`
2. 拷 `Info.plist` + 图标
3. `ldid -S` 伪签名（TrollStore 装的时候会重签，这步只为本地自测）
4. `pack_tipa.py --app build/Observer.app --out Observer.tipa`

想用 Xcode 图形界面：新建 iOS App（Interface 选 Storyboard 也行，删掉 `Main.storyboard`
和 plist 里的 `UIMainStoryboardFile`），把 `Observer/*.swift` 拖进去，Bundle ID 设
`com.observer.app`，Deployment Target 15.0，Product → Build，然后：

```bash
python3 pack_tipa.py --app ~/Library/Developer/Xcode/DerivedData/.../Build/Products/Debug-iphoneos/Observer.app --out Observer.tipa
```

> 注意：从 Xcode 出的 `.app` 带着自己的签名和 `_CodeSignature/`，TrollStore 能装也能覆盖重签，
> 想干净点就先 `rm -rf Observer.app/_CodeSignature` 再打包。

---

## 路线 2 · 白嫖 GitHub Actions 的 macOS（没 Mac 也能出包）

工程里已带 `.github/workflows/build-tipa.yml`：

```bash
git init && git add . && git commit -m "observer"
gh repo create observer --private --source=. --push     # 或网页建仓后 git push
```

push 完去仓库 **Actions → build-tipa → Run workflow**，跑完在 **Artifacts** 里下
`Observer-tipa`（就是 `Observer.tipa`）。整条流水线：macos-14 runner → swiftc 编 arm64 →
ldid → pack_tipa → 校验 `Payload/` 前缀与 zip 完整性 → 上传。

私有仓库也免费用（每月 2000 分钟，这个构建约 2–3 分钟）。Windows 上只需装 `git` + `gh`。

---

## 路线 3 · Linux / WSL + Theos（折腾型）

需要 iOS SDK（从 Xcode 里拷出来或社区镜像）＋ `ldid`，然后：

```bash
export THEOS=~/theos
make -f $THEOS/makefiles/application.mk APPLICATION_NAME=Observer \
     TARGET=iphone:clang:latest:15.0 ARCHS=arm64
```

产物在 `.theos/obj/iphone/`，再 `pack_tipa.py --app ...`。这条路工具链版本对不齐很容易卡住，
**优先选路线 1 或 2**。

---

## `.tipa` 结构（自检用）

```
Xxx.tipa (zip)
└── Payload/
    └── Xxx.app/
        ├── Xxx            ← 可执行文件（0644 也行，TrollStore 会重签；但有执行位更稳）
        ├── Info.plist     ← 必须有 CFBundleExecutable / CFBundleIdentifier / MinimumOSVersion
        ├── Assets.car     ← 图标资源（可选）
        └── ...
```

四条硬性要求：

1. 顶层**必须**是 `Payload/`，否则 TrollStore 认不出来；
2. `Info.plist` 的 `CFBundleExecutable` 必须和可执行文件名对得上；
3. 架构必须是 arm64（arm64e 也可，别混 armv7）；
4. 没有 `embedded.mobileprovision` 也没关系——TrollStore 走 CoreTrust 绕过，安装时自动重签。

自检：

```bash
python3 - <<'PY'
import zipfile
z = zipfile.ZipFile("Observer.tipa")
print(z.testzip(), len(z.infolist()))
print([i.filename for i in z.infolist()][:5])
PY
```

---

## 装到手机

1. 手机装好 TrollStore（对应系统版本）
2. 把 `.tipa` 传到手机（AirDrop / 文件 App / 局域网页）
3. 文件 App 里点开 → 分享 → **TrollStore** → Install
4. 首次启动允许相机权限

---

## 常见坑

| 现象 | 原因 | 处理 |
|---|---|---|
| TrollStore 提示 "not a valid tipa" | 顶层不是 `Payload/`，或 zip 里混了 `__MACOSX`/`.DS_Store` | 用 `pack_tipa.py` 重打，它会跳过目录项 |
| 装上闪退 | 架构不对（x86_64 模拟器包）或最低系统版本高于手机 | 检查 `lipo -info`，把 `MinimumOSVersion` 调到手机系统以下 |
| 打开白屏 | `Info.plist` 有 `UIMainStoryboardFile` 但包里没有 storyboard | 删掉该键，或补 storyboard |
| 图标是旧的 | 图标在 `Assets.car` 里，只换了松散 PNG | 删 `CFBundleIconName` 让它回落 PNG，或在 Mac 上 `assetutil --compile` |
| 装完名字没变 | 改的是 `CFBundleName`，桌面显示 `CFBundleDisplayName` | 两个都改 |


