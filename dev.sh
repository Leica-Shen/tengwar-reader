#!/bin/bash
# 开发构建：保留 --snapshot / --eval 自检模式
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/Tengwar Reader.app"
SDK="$(xcrun --show-sdk-path)"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -Osize -whole-module-optimization -sdk "$SDK" -target arm64-apple-macos12.0 \
  -o "$APP/Contents/MacOS/TengwarReader" "$ROOT"/src/*.swift \
  -framework AppKit -framework WebKit -framework UniformTypeIdentifiers
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT"/resources/renderer.js "$ROOT"/resources/style.css "$APP/Contents/Resources/"
cp "$ROOT"/resources/AppIcon.icns "$APP/Contents/Resources/" 2>/dev/null || true
codesign --force --deep --sign - "$APP" >/dev/null 2>&1
echo "dev build: $APP"
