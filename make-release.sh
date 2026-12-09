#!/bin/bash
# 生成可分发的 zip（用于手动上传到 GitHub Releases）
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT"
./build.sh
VER="$(git describe --tags --abbrev=0 2>/dev/null || echo dev)"
OUT="build/TengwarReader-${VER}-macos.zip"
rm -f "$OUT"
cd build
ditto -c -k --sequesterRsrc --keepParent "Tengwar Reader.app" "../$(basename "$OUT")"
cd ..
echo "==> $OUT  ($(du -h "$OUT" | cut -f1))"
