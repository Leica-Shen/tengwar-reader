#!/usr/bin/env python3
"""MD 阅读器图标（v3）
- 白底黑字极简；主体为大号 Apple 标志，下方为精灵语（Tengwar）风格字形署名。
- Apple 网格：1024 画布内内容区 824x824（四周留 100），圆角 185.4，柔和投影。
"""
from PIL import Image, ImageDraw, ImageFilter, ImageFont
import math

S, K = 1024, 4
C = S * K
INSET = 100
RADIUS = 185.4
INK = (12, 12, 14, 255)
WHITE = (255, 255, 255, 255)

def P(v):
    return int(round(v * K))

# 投影
shadow = Image.new("RGBA", (C, C), (0, 0, 0, 0))
ImageDraw.Draw(shadow).rounded_rectangle(
    [P(INSET), P(INSET + 10), P(S - INSET), P(S - INSET + 10)],
    radius=P(RADIUS), fill=(0, 0, 0, 46))
shadow = shadow.filter(ImageFilter.GaussianBlur(P(10)))

img = Image.new("RGBA", (C, C), (0, 0, 0, 0))
img.alpha_composite(shadow)
d = ImageDraw.Draw(img)
d.rounded_rectangle([P(INSET), P(INSET), P(S - INSET), P(S - INSET)],
                    radius=P(RADIUS), fill=WHITE, outline=(226, 226, 231, 255), width=P(3))

# ---------- 大字 Apple 标志 ----------
try:
    apple_font = ImageFont.truetype("/System/Library/Fonts/SFNS.ttf", P(410))
    bbox = d.textbbox((0, 0), "\uf8ff", font=apple_font)
    gw, gh = bbox[2] - bbox[0], bbox[3] - bbox[1]
    tx = P(512) - gw / 2 - bbox[0]
    ty = P(368) - gh / 2 - bbox[1]
    d.text((tx, ty), "\uf8ff", font=apple_font, fill=INK)
    print("apple logo box: %.0f x %.0f (design units)" % (gw / K, gh / K))
except Exception as e:
    print("apple glyph skipped:", e)

# ---------- Tengwar 字形（单独图层后缩放） ----------
layer = Image.new("RGBA", (C, C), (0, 0, 0, 0))
g = ImageDraw.Draw(layer)

STEM_W, BOW_W, DOT_R = 42, 40, 20

def stem(x, top, bottom):
    g.line([(P(x), P(top)), (P(x), P(bottom))], fill=INK, width=P(STEM_W))
    for y in (top, bottom):
        r = STEM_W / 2
        g.ellipse([P(x - r), P(y - r), P(x + r), P(y + r)], fill=INK)

def bow(x, top, bottom, reach, width=BOW_W, end_deg=74):
    rx, ry = reach - x, (bottom - top) / 2
    cy = (top + bottom) / 2
    g.arc([P(x - rx), P(cy - ry), P(x + rx), P(cy + ry)], start=-90, end=end_deg,
          fill=INK, width=P(width))
    r = width / 2
    g.ellipse([P(x - r), P(top - r), P(x + r), P(top + r)], fill=INK)
    a = math.radians(end_deg)
    ex, ey = x + rx * math.cos(a), cy + ry * math.sin(a)
    g.ellipse([P(ex - r), P(ey - r), P(ex + r), P(ey + r)], fill=INK)

def dot(x, y, r=DOT_R):
    g.ellipse([P(x - r), P(y - r), P(x + r), P(y + r)], fill=INK)

stem(300, 268, 612)
bow(300, 296, 404, 428)
bow(300, 470, 578, 410)
dot(300, 218)

stem(580, 268, 612)
bow(580, 296, 424, 700)
g.line([(P(556), P(218)), (P(610), P(218))], fill=INK, width=P(22))
for x in (556, 610):
    r = 11
    g.ellipse([P(x - r), P(218 - r), P(x + r), P(218 + r)], fill=INK)

# 缩放并放置：字形作为署名，居中在 y≈740
s = 0.40
small = layer.resize((int(C * s), int(C * s)), Image.LANCZOS)
bxs = small.getbbox()
cw, ch = int((bxs[2] - bxs[0]) / K), int((bxs[3] - bxs[1]) / K)
px = P(512) - (bxs[2] + bxs[0]) // 2
py = P(752) - (bxs[3] + bxs[1]) // 2
img.alpha_composite(small, (px, py))
print("tengwar wordmark: %.0f x %.0f at y=%d" % (cw, ch, 752))

img = img.resize((S, S), Image.LANCZOS)
img.save("resources/AppIcon_1024.png")
print("ok 1024")
