#!/usr/bin/env python3
"""把 1024 的 PNG 生成为完整 iconset 并打包 icns。"""
import os, shutil, subprocess
from PIL import Image

SRC = "resources/AppIcon_1024.png"
SET = "/tmp/MDIcon.iconset"
shutil.rmtree(SET, ignore_errors=True)
os.makedirs(SET, exist_ok=True)

im = Image.open(SRC).convert("RGBA")
specs = {
    "icon_16x16.png": 16, "icon_32x32.png": 32,
    "icon_128x128.png": 128, "icon_256x256.png": 256,
}
for name, px in specs.items():
    im.resize((px, px), Image.LANCZOS).save(os.path.join(SET, name))

subprocess.run(["iconutil", "-c", "icns", SET, "-o", "resources/AppIcon.icns"], check=True)
print("icns ->", os.path.getsize("resources/AppIcon.icns"), "bytes")
