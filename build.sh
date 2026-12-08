#!/bin/bash
# 观测者 Observer —— 一键构建 .app 并打成 .tipa（在 macOS 上执行）
# 依赖：Xcode Command Line Tools（xcode-select --install）+ python3
set -euo pipefail

APP_NAME="Observer"
DISPLAY_NAME="观测者"
BUNDLE_ID="com.observer.app"
MIN_IOS="15.0"
ROOT="$(cd "$(dirname "$0")" && pwd)"
SRC="$ROOT/Observer"
ADV="$SRC/Advanced"
BUILD="$ROOT/build"
APP="$BUILD/$APP_NAME.app"

echo "==> 清理"
rm -rf "$BUILD"
mkdir -p "$APP"

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"

echo "==> 编译 ObjC 桥接（FrontBoard 悬浮 / IOHID 注入 / 进程枚举）"
OBJ_FILES=()
if [ -f "$ADV/OverlayBridge.m" ]; then
  xcrun -sdk iphoneos clang \
    -target arm64-apple-ios$MIN_IOS \
    -isysroot "$SDK" \
    -fobjc-arc -O2 -fmodules \
    -I "$ADV" \
    -c "$ADV/OverlayBridge.m" \
    -o "$BUILD/OverlayBridge.o"
  OBJ_FILES+=("$BUILD/OverlayBridge.o")
fi

echo "==> 编译内核模块（kfund / libkfd）"
KSRC="$SRC/Kernel"
KFLAGS=(-target arm64-apple-ios$MIN_IOS -isysroot "$SDK" -fobjc-arc -fmodules -O1 -Dexit=obs_kfd_exit_hook -include "$KSRC/obs_prefix.h"
        -I "$KSRC" -I "$KSRC/libkfd" -I "$KSRC/fun" -I "$KSRC/kpf"
        -Wno-everything)
if [ -d "$KSRC" ]; then
  # 纯 C 入口
  xcrun -sdk iphoneos clang "${KFLAGS[@]}" -x objective-c -c "$KSRC/obs_kernel.m" -o "$BUILD/obs_kernel.o"
  OBJ_FILES+=("$BUILD/obs_kernel.o")
  # fun / kpf 下的 ObjC 与 C
  for f in "$KSRC"/fun/*.m "$KSRC"/fun/*.c "$KSRC"/fun/ppl/*.m "$KSRC"/kpf/*.m; do
    [ -f "$f" ] || continue
    case "$(basename "$f")" in
      grant_full_disk_access.m|vm_unaligned_copy_switch_race.c) continue ;;   # macOS 专用，iOS 无对应 API
    esac
    o="$BUILD/$(basename "${f%.*}").o"
    if [[ "$f" == *.c ]]; then
      xcrun -sdk iphoneos clang "${KFLAGS[@]}" -c "$f" -o "$o"
    else
      xcrun -sdk iphoneos clang "${KFLAGS[@]}" -c "$f" -o "$o"
    fi
    OBJ_FILES+=("$o")
  done
  echo "    内核目标文件: ${#OBJ_FILES[@]} 个"
fi

echo "==> 编译 Swift (arm64, iOS $MIN_IOS)"
SWIFT_SOURCES=("$SRC"/*.swift)
if ls "$ADV"/*.swift >/dev/null 2>&1; then
  SWIFT_SOURCES+=("$ADV"/*.swift)
fi

xcrun -sdk iphoneos swiftc \
  -target arm64-apple-ios$MIN_IOS \
  -sdk "$SDK" \
  -swift-version 5 \
  -O -whole-module-optimization \
  -import-objc-header "$ADV/Bridge.h" \
  -framework UIKit -framework Foundation -framework AVFoundation -framework IOKit \
  -framework CoreGraphics -framework Metal -framework MetalKit \
  -framework QuartzCore -framework IOSurface -framework CoreVideo \
  -Xlinker -weak_framework -Xlinker FrontBoard \
  -Xlinker -weak_framework -Xlinker FrontBoardServices \
  -Xlinker -weak_framework -Xlinker BackBoardServices \
  -Xlinker -weak_framework -Xlinker RunningBoardServices \
  -o "$APP/$APP_NAME" \
  "${SWIFT_SOURCES[@]}" \
  "${OBJ_FILES[@]}"

echo "==> 拷贝 Info.plist 与资源"
cp "$SRC/Info.plist" "$APP/Info.plist"
for f in "$SRC"/AppIcon60x60@2x.png "$SRC"/AppIcon60x60@3x.png; do
  [ -f "$f" ] && cp "$f" "$APP/"
done

echo "==> 签名（必须携带 task_for_pid-allow，否则读不了游戏内存）"
ENT="$SRC/entitlements.plist"
if command -v ldid >/dev/null 2>&1; then
  ldid -S"$ENT" "$APP/$APP_NAME"
  echo "   ldid 签名完成"
else
  echo "   未装 ldid，改用 codesign 临时签名（同样带 entitlement）"
  codesign -s - --entitlements "$ENT" --force --deep "$APP" 2>&1 | tail -2
fi

echo "==> 校验签名内 entitlement"
codesign -d --entitlements :- "$APP" 2>/dev/null | tr -d '\n' | sed 's/></>\n</g' | grep -E "task_for_pid|platform-application|cs.debugger|system-task" || echo "   ⚠️ 没读出预期 entitlement，务必检查"

echo "==> 打包 .tipa"
python3 "$ROOT/pack_tipa.py" --app "$APP" --out "$ROOT/Observer.tipa"

echo "==> 完成: $ROOT/Observer.tipa  (显示名: $DISPLAY_NAME)"






