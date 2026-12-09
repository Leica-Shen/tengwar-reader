#!/bin/bash
# 构建 MD 阅读器 .app（ad-hoc 签名，本地使用）
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP_NAME="Tengwar Reader"
APP="$ROOT/build/$APP_NAME.app"
SDK="$(xcrun --show-sdk-path)"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 Swift 源码"
swiftc -Osize -whole-module-optimization -D RELEASE -sdk "$SDK" -target arm64-apple-macos12.0 \
  -Xlinker -dead_strip \
  -o "$APP/Contents/MacOS/TengwarReader" \
  "$ROOT"/src/*.swift \
  -framework AppKit -framework WebKit -framework UniformTypeIdentifiers

strip -x "$APP/Contents/MacOS/TengwarReader" 2>/dev/null || true

echo "==> 拷贝资源"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
python3 - "$ROOT" "$APP/Contents/Resources" <<'MINIFY'
import re, sys, pathlib
root, dst = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
js = (root / "resources/renderer.js").read_text()
js = re.sub(r"/\*.*?\*/", "", js, flags=re.S)
js = "\n".join(l.rstrip() for l in js.splitlines() if l.strip() and not l.strip().startswith("//"))
(dst / "renderer.js").write_text(js)

css = (root / "resources/style.css").read_text()
css = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
css = re.sub(r"\s+", " ", css)
css = re.sub(r"\s*([{}:;,])\s*", r"\1", css)
(dst / "style.css").write_text(css)
print("minified:", len(js), "bytes js,", len(css), "bytes css")
MINIFY
[ -f "$ROOT/resources/AppIcon.icns" ] && cp "$ROOT/resources/AppIcon.icns" "$APP/Contents/Resources/"

echo "==> 规范文件权限（避免 600 导致装到 /Applications 后无法读取）"
chmod -R a+rX "$APP"

echo "==> 签名（ad-hoc）"
codesign --force --deep --sign - "$APP"
codesign --verify --verbose=1 "$APP" 2>&1 | tail -2

echo "==> 完成: $APP"
