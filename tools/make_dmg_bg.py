#!/usr/bin/env python3
"""生成 DMG 安装窗口背景（@1x 与 @2x）"""
from PIL import Image, ImageDraw, ImageFont

W, H = 600, 420
INK = (24, 26, 32, 255)
SOFT = (110, 116, 128, 255)

def draw(scale: int) -> Image.Image:
    w, h = W * scale, H * scale
    img = Image.new("RGBA", (w, h), (255, 255, 255, 255))
    d = ImageDraw.Draw(img)

    def font(size, bold=False):
        path = "/System/Library/Fonts/Supplemental/Arial Bold.ttf" if bold \
            else "/System/Library/Fonts/Supplemental/Arial.ttf"
        return ImageFont.truetype(path, size * scale)

    # 标题
    d.text((w // 2, 52 * scale), "Install Tengwar Reader",
           font=font(22, True), fill=INK, anchor="mm")
    d.text((w // 2, 84 * scale), "Drag the app into the Applications folder",
           font=font(13), fill=SOFT, anchor="mm")

    # 拖拽箭头
    cy = 235 * scale
    x1, x2 = 250 * scale, 350 * scale
    d.line([(x1, cy), (x2 - 26 * scale, cy)], fill=(190, 196, 208, 255), width=6 * scale)
    d.polygon([(x2, cy), (x2 - 30 * scale, cy - 16 * scale), (x2 - 30 * scale, cy + 16 * scale)],
              fill=(190, 196, 208, 255))

    # 底部提示
    d.text((w // 2, 372 * scale), "macOS 12+ · ad-hoc signed",
           font=font(11), fill=(150, 156, 168, 255), anchor="mm")
    return img

draw(1).save("resources/dmg-background.png")
draw(2).save("resources/dmg-background@2x.png")
print("background ok")
