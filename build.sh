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
  -framework UIKit -framework Foundation -framework AVFoundation \
  -framework CoreGraphics -framework Metal -framework MetalKit \
  -o "$APP/$APP_NAME" \
  "${SWIFT_SOURCES[@]}" \
  "${OBJ_FILES[@]}"

echo "==> 拷贝 Info.plist 与资源"
cp "$SRC/Info.plist" "$APP/Info.plist"
for f in "$SRC"/AppIcon60x60@2x.png "$SRC"/AppIcon60x60@3x.png; do
  [ -f "$f" ] && cp "$f" "$APP/"
done

echo "==> 伪签名（TrollStore 安装时会重签，这里只为本地自签调试）"
if command -v ldid >/dev/null 2>&1; then
  ldid -S"$SRC/entitlements.plist" "$APP/$APP_NAME" 2>/dev/null || ldid -S "$APP/$APP_NAME"
else
  echo "   (未找到 ldid，跳过；不影响 TrollStore 安装)"
fi

echo "==> 打包 .tipa"
python3 "$ROOT/pack_tipa.py" --app "$APP" --out "$ROOT/Observer.tipa"

echo "==> 完成: $ROOT/Observer.tipa  (显示名: $DISPLAY_NAME)"
