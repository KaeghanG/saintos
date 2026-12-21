"""Generate the Dust Devil OS default wallpaper: a desert at dusk with a dust devil.

Usage: python make-wallpaper.py <out.png> [width] [height]
Needs Pillow. Same output every run (fixed random seed).
"""
import math
import random
import sys

from PIL import Image, ImageDraw, ImageFilter

out = sys.argv[1]
W = int(sys.argv[2]) if len(sys.argv) > 2 else 2560
H = int(sys.argv[3]) if len(sys.argv) > 3 else 1440
rng = random.Random(1979)


def lerp(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(a, b))


# Sky: deep violet at the top, burnt orange to sand at the horizon.
stops = [(0.0, (34, 20, 48)), (0.45, (120, 48, 72)), (0.72, (224, 122, 58)), (0.80, (240, 186, 120))]
sky = Image.new("RGB", (W, H))
px = sky.load()
assert px is not None
for y in range(H):
    t = y / H
    for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
        if t0 <= t <= t1:
            col = lerp(c0, c1, (t - t0) / (t1 - t0))
            break
    else:
        col = stops[-1][1]
    for x in range(W):
        px[x, y] = col

img = sky.convert("RGBA")

# Low sun glow near the horizon.
glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
g = ImageDraw.Draw(glow)
cx, cy = int(W * 0.68), int(H * 0.74)
for r in range(int(H * 0.35), 0, -6):
    a = int(90 * (1 - r / (H * 0.35)) ** 2)
    g.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(255, 214, 150, a))
img = Image.alpha_composite(img, glow)

# The dust devil: a twisting funnel of translucent dust rings, wide at the top.
dust = Image.new("RGBA", (W, H), (0, 0, 0, 0))
d = ImageDraw.Draw(dust)
base_x, base_y, top_y = W * 0.30, H * 0.80, H * 0.22
steps = 220
for i in range(steps):
    t = i / steps                                  # 0 at the ground, 1 at the top
    y = base_y - (base_y - top_y) * t
    width = 18 + 260 * t ** 1.6
    sway = math.sin(t * 5.2) * 40 * t + math.sin(t * 13) * 6
    x = base_x + sway + 120 * t ** 2
    h = 10 + 14 * t
    a = int(70 * (1 - t) + 28)
    shade = lerp((236, 184, 128), (178, 112, 92), t)
    d.ellipse((x - width / 2, y - h / 2, x + width / 2, y + h / 2), outline=shade + (a,), width=4)
    for _ in range(3):                             # loose dust around the funnel
        rx = x + rng.uniform(-width * 0.7, width * 0.7)
        ry = y + rng.uniform(-h, h)
        s = rng.uniform(1, 3)
        d.ellipse((rx - s, ry - s, rx + s, ry + s), fill=shade + (rng.randint(20, 60),))
dust = dust.filter(ImageFilter.GaussianBlur(2.2))
img = Image.alpha_composite(img, dust)

# Dunes: layered silhouettes, darker in front.
dunes = ImageDraw.Draw(img)
layers = [
    (0.78, 0.035, (150, 74, 60, 255), 1.3),
    (0.84, 0.045, (104, 50, 52, 255), 2.1),
    (0.91, 0.050, (58, 30, 40, 255), 3.4),
]
for base, amp, col, freq in layers:
    pts: list[tuple[float, float]] = [(0, H)]
    phase = rng.uniform(0, math.tau)
    for x in range(0, W + 8, 8):
        u = x / W
        y = H * (base - amp * (math.sin(u * math.tau * freq + phase) * 0.6 + math.sin(u * math.tau * freq * 2.3 + phase) * 0.4))
        pts.append((x, y))
    pts.append((W, H))
    dunes.polygon(pts, fill=col)

img.convert("RGB").save(out, optimize=True)
print("wrote", out)
