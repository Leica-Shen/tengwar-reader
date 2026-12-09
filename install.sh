#!/bin/bash
# 安装 MD 阅读器到 /Applications 并注册 .md 文件关联
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Tengwar Reader"
SRC="$ROOT/build/$APP_NAME.app"

# 优先装到系统 /Applications；无写权限时退到用户级 ~/Applications
if [ -w /Applications ]; then
  DEST="/Applications/$APP_NAME.app"
else
  DEST="$HOME/Applications/$APP_NAME.app"
  mkdir -p "$HOME/Applications"
fi

[ -d "$SRC" ] || { echo "先运行 ./build.sh 生成 $SRC"; exit 1; }

echo "==> 关闭正在运行的旧实例"
osascript -e "tell application \"$APP_NAME\" to quit" 2>/dev/null || true
sleep 0.6

echo "==> 拷贝到 /Applications"
rm -rf "$DEST"
cp -R "$SRC" "$DEST"

echo "==> 向 LaunchServices 注册"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
"$LSREGISTER" -f "$DEST"

echo "==> 校验签名与 Info.plist"
codesign --verify --verbose=1 "$DEST" 2>&1 | tail -2
/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$DEST/Contents/Info.plist"

echo "==> 已安装: $DEST"
echo "提示：执行 ./set-default.sh 可让 .md / .xlsx / .csv 默认用它打开"
