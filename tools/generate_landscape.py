#!/usr/bin/env python3
"""Generate the bundled dusk scene for first launch and standalone tests."""
from math import sin, cos, exp
from pathlib import Path
from random import Random
from PIL import Image, ImageDraw

rng = Random(41)
w, h = 1280, 720
sky = Image.new("RGB", (w, h))
draw = ImageDraw.Draw(sky)
for y in range(h):
    t = min(1, y / 470)
    draw.line((0, y, w, y), (int(28+227*t), int(29+98*t), int(91+60*t)))
for _ in range(205):
    x, y = rng.randrange(w), rng.randrange(320)
    draw.ellipse((x-2, y-2, x+2, y+2), "#b1faff")
draw.ellipse((684, 115, 994, 425), "#ffefb1")
for y in range(285, 405, 20):
    draw.rectangle((684, y, 994, y+2+(y-285)//14), "#ff9698")
for layer, color in enumerate(("#b979b4", "#6e60a2", "#38366b", "#151b43")):
    ridge = []
    for x in range(0, w+16, 16):
        y = 205 + 62*layer + 125*exp(-((x-825)/230)**2)
        y += 55*sin(x/91+layer*1.7) + 26*cos(x/40) + rng.randrange(-17, 18)
        ridge.append((x, y))
    draw.polygon(ridge+[(w, h), (0, h)], color)
water = sky.crop((0, 190, w, 455)).transpose(Image.Transpose.FLIP_TOP_BOTTOM)
for y in range(water.height):
    row = water.crop((0, y, w, y+1))
    sky.paste(Image.blend(row, Image.new("RGB", row.size, "#092044"), 0.24+y/600),
              (0, y+455))
    if rng.random() < 0.32:
        x = rng.randrange(710, 960)
        draw.line((x, y+455, x+rng.randrange(10, 125), y+455), "#ffc99d", 3)
sky.save(Path(__file__).resolve().parents[1] / "contents/assets/dusk.png")
