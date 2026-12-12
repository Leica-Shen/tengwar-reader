#!/bin/bash
# 生成带拖拽安装布局的 DMG
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"

APP_NAME="Tengwar Reader"
VOL_NAME="Tengwar Reader"
# 版本号以 Info.plist 为准（tag 可能滞后）
VER="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist 2>/dev/null || echo dev)"
OUT="build/TengwarReader-v${VER}-macos.dmg"
STAGE="build/dmg-stage"
RW="build/tmp-rw.dmg"

./build.sh
rm -rf "$STAGE" "$RW" "$OUT"
mkdir -p "$STAGE/.background"
cp -R "build/${APP_NAME}.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp resources/dmg-background.png resources/dmg-background@2x.png "$STAGE/.background/"

hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGE" -ov -format UDRW -fs HFS+ "$RW" >/dev/null
MNT="/Volumes/$VOL_NAME"
hdiutil attach "$RW" -nobrowse -noautoopen >/dev/null

# 让 Finder 记住窗口布局与背景（无 Finder 权限时自动降级，不影响可用性）
osascript <<APPLESCRIPT >/dev/null 2>&1 || echo "  (窗口布局设置被跳过，DMG 仍可用)"
tell application "Finder"
  tell disk "$VOL_NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 160, 800, 590}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 120
    set background picture of opts to file ".background:dmg-background.png"
    set position of item "${APP_NAME}.app" of container window to {150, 215}
    set position of item "Applications" of container window to {450, 215}
    update without registering applications
    delay 1
    close
  end tell
end tell
APPLESCRIPT

sync
hdiutil detach "$MNT" >/dev/null || hdiutil detach "$MNT" -force >/dev/null
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT" >/dev/null
rm -rf "$STAGE" "$RW"
echo "==> $OUT  ($(du -h "$OUT" | cut -f1))"
