#!/bin/bash
# 将 .md / .xlsx / .csv 的默认打开程序设为 Tengwar Reader
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
swift "$ROOT/tools/set_default.swift" app.tengwar.reader
