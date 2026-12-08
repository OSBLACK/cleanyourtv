#!/usr/bin/env python3
"""Draws wallpaper.jpg for the Omarchy-style theme from code alone: a Tokyo Night navy backdrop, a faint
dot grid, and a few tiled "windows" with thin blue-to-violet borders, the way a tiling window manager lays
them out. No photos, logos or fonts are used, so anyone can redraw it.

    python3 make_wallpaper.py        # needs Pillow and NumPy; writes wallpaper.jpg beside this file

Kept dark on purpose: the clock (top left), the buttons (top right) and the dock (bottom third) are
drawn for a near-black background, so the windows sit in the middle band and fade out towards the edges.
"""
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

W, H = 1920, 1080
S = 2
w, h = W * S, H * S

BG_TOP = np.array([0x1a, 0x1b, 0x26], float)     # Tokyo Night background
BG_BOTTOM = np.array([0x11, 0x11, 0x19], float)  # darker under the dock
BLUE = np.array([0x7a, 0xa2, 0xf7], float)
VIOLET = np.array([0xbb, 0x9a, 0xf7], float)
GRID = (0x56, 0x5f, 0x89)                        # Tokyo Night comment grey

# Background: vertical gradient plus a soft blue haze right of centre.
y = np.linspace(0, 1, h)[:, None, None]
x = np.linspace(0, 1, w)[None, :, None]
img = BG_TOP * (1 - y) + BG_BOTTOM * y
haze = np.exp(-(((x - 0.66) / 0.30) ** 2 + ((y - 0.40) / 0.25) ** 2))
img = img + haze * (BLUE - BG_TOP) * 0.10
base = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))

# Dot grid, every 48 px, faint.
dots = Image.new("L", (w, h), 0)
d = ImageDraw.Draw(dots)
step = 48 * S
for gy in range(step // 2, h, step):
    for gx in range(step // 2, w, step):
        d.ellipse([gx - S, gy - S, gx + S, gy + S], fill=34)
base.paste(Image.new("RGB", (w, h), GRID), (0, 0), dots)

# Tiled windows: a master pane and a stack, with a gap, in the middle band of the screen.
def border_gradient(box):
    x0, y0, x1, y1 = box
    t = np.linspace(0, 1, x1 - x0)[None, :, None]
    row = BLUE * (1 - t) + VIOLET * t
    return Image.fromarray(np.repeat(row, y1 - y0, axis=0).astype(np.uint8))

gap = 14 * S
radius = 10 * S
left, top, right, bottom = int(0.40 * w), int(0.20 * h), int(0.94 * w), int(0.62 * h)
mid = left + int((right - left) * 0.56)
stack_mid = top + (bottom - top) // 2
panes = [
    (left, top, mid - gap // 2, bottom),
    (mid + gap // 2, top, right, stack_mid - gap // 2),
    (mid + gap // 2, stack_mid + gap // 2, right, bottom),
]
glow = Image.new("RGB", (w, h), (0, 0, 0))
for i, (x0, y0, x1, y1) in enumerate(panes):
    active = i == 0
    # Pane fill: slightly lighter than the background.
    fill = Image.new("L", (w, h), 0)
    ImageDraw.Draw(fill).rounded_rectangle([x0, y0, x1, y1], radius, fill=60 if active else 40)
    base.paste(Image.new("RGB", (w, h), (0x24, 0x28, 0x3b)), (0, 0), fill)
    # Border: 2 px, blue to violet on the focused pane, grey on the others.
    ring = Image.new("L", (w, h), 0)
    rd = ImageDraw.Draw(ring)
    rd.rounded_rectangle([x0, y0, x1, y1], radius, outline=200 if active else 70, width=2 * S)
    colour = border_gradient((x0, y0, x1, y1)) if active else Image.new("RGB", (x1 - x0, y1 - y0), GRID)
    layer = Image.new("RGB", (w, h), (0, 0, 0))
    layer.paste(colour, (x0, y0))
    base.paste(layer, (0, 0), ring)
    if active:
        glow.paste(layer, (0, 0), ring)
    # A few "text lines" inside each pane, like a terminal.
    lines = Image.new("L", (w, h), 0)
    ld = ImageDraw.Draw(lines)
    rng = np.random.default_rng(7 + i)
    ly = y0 + 28 * S
    while ly < y1 - 28 * S:
        length = int((x1 - x0 - 56 * S) * rng.uniform(0.2, 0.85))
        ld.rounded_rectangle([x0 + 28 * S, ly, x0 + 28 * S + length, ly + 6 * S], 3 * S, fill=46 if active else 30)
        ly += 22 * S
    tint = (0x9e, 0xce, 0x6a) if active else (0xa9, 0xb1, 0xd6)
    base.paste(Image.new("RGB", (w, h), tint), (0, 0), lines)

# Soft glow around the focused pane's border.
glow = glow.filter(ImageFilter.GaussianBlur(18 * S))
base = Image.fromarray(np.clip(np.asarray(base, float) + np.asarray(glow, float) * 0.35, 0, 255).astype(np.uint8))

# Fade the panes out towards the edges and the bottom so the clock, buttons and dock stay on dark.
arr = np.asarray(base, float)
yy = np.linspace(0, 1, h)[:, None]
xx = np.linspace(0, 1, w)[None, :]
backdrop = (BG_TOP[None, None, :] * (1 - yy[:, :, None]) + BG_BOTTOM[None, None, :] * yy[:, :, None])
keep = np.clip((yy - 0.10) / 0.10, 0, 1) * np.clip((0.72 - yy) / 0.12, 0, 1)
keep = keep * np.clip((xx - 0.30) / 0.12, 0, 1)
keep = keep[:, :, None] * np.ones((1, w, 1))
arr = backdrop + (arr - backdrop) * (0.25 + 0.75 * keep)
out = Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8)).resize((W, H), Image.LANCZOS)
dest = Path(__file__).resolve().parent / "wallpaper.jpg"
out.save(dest, "JPEG", quality=86, optimize=True, progressive=True)
print(f"wrote {dest} ({dest.stat().st_size // 1024} KB)")
