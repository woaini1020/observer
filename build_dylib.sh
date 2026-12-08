#!/bin/bash
# 编译注入用 dylib（macOS 上执行）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
SRC="$ROOT/Observer"
ADV="$SRC/Advanced"
OUT="$ROOT/build/ObserverCore.dylib"
SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
MIN_IOS="15.0"
mkdir -p "$ROOT/build"

echo "==> ObjC"
xcrun -sdk iphoneos clang -target arm64-apple-ios$MIN_IOS -isysroot "$SDK" \
  -fobjc-arc -O2 -I "$ADV" -c "$ADV/OverlayBridge.m" -o "$ROOT/build/OverlayBridge.o"
xcrun -sdk iphoneos clang -target arm64-apple-ios$MIN_IOS -isysroot "$SDK" \
  -fobjc-arc -O2 -I "$ADV" -c "$SRC/DylibEntry.m" -o "$ROOT/build/DylibEntry.o"

echo "==> Swift -> dylib"
SWIFT_FILES=()
for f in "$SRC"/*.swift "$ADV"/*.swift; do
  case "$(basename "$f")" in
    AppDelegate.swift|SceneDelegate.swift) continue ;;   # dylib 不要 app 入口
  esac
  SWIFT_FILES+=("$f")
done

xcrun -sdk iphoneos swiftc \
  -target arm64-apple-ios$MIN_IOS -sdk "$SDK" -swift-version 5 -O \
  -emit-library -module-name ObserverCore \
  -import-objc-header "$ADV/Bridge.h" \
  -framework UIKit -framework Foundation -framework AVFoundation -framework CoreGraphics \
  -Xlinker -install_name -Xlinker "@executable_path/ObserverCore.dylib" \
  -o "$OUT" \
  "${SWIFT_FILES[@]}" \
  "$ROOT/build/OverlayBridge.o" "$ROOT/build/DylibEntry.o"

echo "==> 签名"
codesign -s - --entitlements "$SRC/entitlements.plist" --force "$OUT" 2>/dev/null || true
ls -lh "$OUT"
echo "==> 完成: $OUT"
echo "    用 TrollFools 把这个 dylib 注入到 com.tencent.tmgp.dfm"
