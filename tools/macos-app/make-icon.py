#!/usr/bin/env python3
# ═══════════════════════════════════════════════════════════════
#  同花损 · .app 图标生成（1024×1024 PNG）
#  用法： python3 make-icon.py 输出路径.png
#  需要 Pillow（macOS 上也可用系统 /usr/bin/python3 + 内置字体）
# ═══════════════════════════════════════════════════════════════
import sys

try:
    from PIL import Image, ImageDraw, ImageFont
except ImportError:
    print('需要 Pillow：pip3 install Pillow', file=sys.stderr)
    sys.exit(2)

OUT = sys.argv[1] if len(sys.argv) > 1 else 'icon-1024.png'
S = 1024

FONT_CANDIDATES = [
    ('/System/Library/Fonts/STHeiti Medium.ttc', 0),
    ('/System/Library/Fonts/Hiragino Sans GB.ttc', 0),
    ('/System/Library/Fonts/Supplemental/Songti.ttc', 0),
    ('/Library/Fonts/Arial Unicode.ttf', 0),
]

RED = '#e01f26'


def load_font(size):
    for path, idx in FONT_CANDIDATES:
        try:
            return ImageFont.truetype(path, size, index=idx)
        except Exception:
            continue
    raise SystemExit('找不到可以绘制「亏」的中文字体')


def center_text(draw, box, text, font, fill):
    x0, y0, x1, y1 = box
    l, t, r, b = draw.textbbox((0, 0), text, font=font)
    draw.text((x0 + (x1 - x0 - (r - l)) / 2 - l,
               y0 + (y1 - y0 - (b - t)) / 2 - t), text, font=font, fill=fill)


img = Image.new('RGBA', (S, S), (0, 0, 0, 0))

pad = int(S * 0.075)
radius = int(S * 0.225)
box = (pad, pad, S - 1 - pad, S - 1 - pad)
draw = ImageDraw.Draw(img)
draw.rounded_rectangle(box, radius=radius, fill=RED)
font = load_font(int(S * 0.60))
center_text(draw, box, '亏', font, '#fff')

img.save(OUT, 'PNG')
print(OUT)
