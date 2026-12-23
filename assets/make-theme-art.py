"""Generate the SaintOS theme art: a wallpaper and an emblem for each theme.

Usage:
    python make-theme-art.py wallpaper THEME OUT.jpg [WIDTH HEIGHT]     (default 3840 2160)
    python make-theme-art.py emblem THEME OUT.png [SIZE]                (default 512, transparent)
    python make-theme-art.py light dawn|dusk|night OUT.jpg [WIDTH HEIGHT]   (Stained Glass in Cathedral light)
    python make-theme-art.py season winter|spring|autumn day|dawn|dusk|night OUT.jpg [WIDTH HEIGHT]
    python make-theme-art.py lock OUTDIR                               (the living lock screen's frames, Stained Glass)
    python make-theme-art.py all ROOTFS                                 (every theme, into ROOTFS/usr/share/saintos/themes)

THEME is stained-glass, eclipse, neon-cathedral or astral. Needs Pillow and NumPy. Same output every run
(fixed random seeds). Everything is drawn here; no outside images.
"""
import math
import random
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

W, H, S = 1600, 900, 1.0   # canvas size; S scales pixel sizes (1.0 at 1600 wide)


def setup(w, h):
    global W, H, S
    W, H, S = w, h, w / 1600


# ── helpers ────────────────────────────────────────────────────────────────
def arr(im):
    return np.asarray(im, np.float32)


def img(a):
    return Image.fromarray(np.clip(a, 0, 255).astype(np.uint8))


def grad_v(stops):
    t = np.linspace(0, 1, H)[:, None, None]
    out = np.zeros((H, 1, 3), np.float32)
    for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
        k = np.clip((t - t0) / max(t1 - t0, 1e-6), 0, 1)
        out = np.where((t >= t0) & (t <= t1), np.array(c0) * (1 - k) + np.array(c1) * k, out)
    return np.repeat(out, W, axis=1).astype(np.float32)


def grid():
    return np.mgrid[0:H, 0:W].astype(np.float32)


def polar(cx, cy):
    y, x = grid()
    return np.hypot(x - cx, y - cy), np.arctan2(y - cy, x - cx)


def bloom(layer, radii, gains):
    out = arr(layer)
    for r, g in zip(radii, gains):
        out = out + arr(layer.filter(ImageFilter.GaussianBlur(r * S))) * g
    return out


def value_noise(rng, scale):
    scale = max(2, int(scale * S))
    small = rng.random((max(2, H // scale), max(2, W // scale)))
    return arr(Image.fromarray((small * 255).astype(np.uint8)).resize((W, H), Image.Resampling.BICUBIC)) / 255


def fbm(rng, scale, octaves):
    total, amp, norm = 0.0, 1.0, 0.0
    for _ in range(octaves):
        total = total + value_noise(rng, scale) * amp
        norm += amp
        amp *= 0.5
        scale = max(2, scale // 2)
    return total / norm


def starfield(seed, n, tint=(255, 255, 255), big=0):
    rng = random.Random(seed)
    layer = Image.new("RGB", (W, H))
    d = ImageDraw.Draw(layer)
    for _ in range(int(n * W * H / (1600 * 900))):
        x, y = rng.random() * W, rng.random() * H
        b = rng.random() ** 4
        s = (0.5 + b * 1.6) * S
        d.ellipse([x - s, y - s, x + s, y + s], fill=tuple(int(v * (0.25 + 0.75 * b)) for v in tint))
    for _ in range(big):
        x, y = rng.random() * W, rng.random() * H
        L = rng.uniform(6, 16) * S
        w = max(1, int(S))
        d.line([x - L, y, x + L, y], fill=tint, width=w)
        d.line([x, y - L, x, y + L], fill=tint, width=w)
        d.ellipse([x - 2 * S, y - 2 * S, x + 2 * S, y + 2 * S], fill=tint)
    return bloom(layer, (1.5, 5), (0.7, 0.35))


def vignette(a, strength):
    y, x = grid()
    d = np.hypot((x - W / 2) / (W / 2), (y - H / 2) / (H / 2))
    return a * (1 - strength * np.clip(d - 0.35, 0, None) ** 1.6)[..., None]


def mix(c0, c1, k):
    k = k[..., None]
    return np.array(c0, np.float32) * (1 - k) + np.array(c1, np.float32) * k


def glow_rgba(a):
    """Light drawn on black -> RGBA: alpha from brightness, color un-premultiplied."""
    a = np.clip(a, 0, 255)
    alpha = np.clip(a.max(axis=2) / 255 * 1.4, 0, 1)
    rgb = np.where(alpha[..., None] > 0.004, a / np.maximum(alpha[..., None], 0.004), 0)
    return Image.fromarray(np.dstack([np.clip(rgb, 0, 255), alpha * 255]).astype(np.uint8), "RGBA")


# ── Stained glass: a rose window throwing jewel light into a dark nave ─────────
JEWELS = [(150, 20, 38), (24, 48, 150), (20, 40, 120), (34, 70, 170), (130, 18, 34), (196, 140, 40), (18, 92, 70), (84, 30, 128)]
JEWEL_WEIGHTS = [4, 5, 4, 3, 3, 2, 1, 1]


def rose_window(cx, cy, R, seed=7):
    """Glass colors and the lead/stone lines of a rose window centered at (cx, cy) with radius R."""
    rng = random.Random(seed)
    glass = Image.new("RGB", (W, H))
    gd = ImageDraw.Draw(glass)
    lead = Image.new("L", (W, H), 0)
    ld = ImageDraw.Draw(lead)
    lw = lambda px: max(1, round(px * R / 324))   # line widths relative to a 324 px window

    def arc(r, a0, a1, n):
        return [(cx + r * math.cos(a0 + (a1 - a0) * i / n), cy + r * math.sin(a0 + (a1 - a0) * i / n)) for i in range(n + 1)]

    def cell(r0, r1, a0, a1, color):
        n = max(4, int((a1 - a0) * r1 / 5))
        pts = arc(r1, a0, a1, n) + arc(r0, a0, a1, n)[::-1]
        gd.polygon(pts, fill=color)
        if r0 == 0:
            ld.ellipse([cx - r1, cy - r1, cx + r1, cy + r1], outline=255, width=lw(4))
            return
        ld.line(pts + [pts[0]], fill=255, width=lw(4))
        # Split the pane into pieces of glass, each a slightly different shade.
        rm = r0 + (r1 - r0) * rng.uniform(0.35, 0.65)
        am = a0 + (a1 - a0) * rng.uniform(0.3, 0.7)
        ld.line(arc(rm, a0, a1, n), fill=255, width=lw(3))
        gd.polygon(arc(r1, am, a1, n) + arc(rm, am, a1, n)[::-1], fill=tuple(min(255, int(v * rng.uniform(0.7, 1.25))) for v in color))
        ld.line([(cx + rm * math.cos(am), cy + rm * math.sin(am)), (cx + r1 * math.cos(am), cy + r1 * math.sin(am))], fill=255, width=lw(3))

    rings = [(0.0, 0.14, 1), (0.14, 0.32, 8), (0.32, 0.55, 16), (0.55, 0.80, 16), (0.80, 1.0, 32)]
    for ri, (r0, r1, n) in enumerate(rings):
        off = (math.pi / n) * (ri % 2) - math.pi / 2
        for k in range(n):
            a0 = off + 2 * math.pi * k / n
            c = (246, 214, 130) if ri == 0 else rng.choices(JEWELS, JEWEL_WEIGHTS)[0]
            j = rng.uniform(0.75, 1.15)
            cell(r0 * R, r1 * R, a0, a0 + 2 * math.pi / n, tuple(min(255, int(v * j)) for v in c))
    for k in range(8):   # tracery roundels
        a = 2 * math.pi * k / 8 - math.pi / 2 + math.pi / 8
        px, py, pr = cx + 0.675 * R * math.cos(a), cy + 0.675 * R * math.sin(a), 0.115 * R
        gd.ellipse([px - pr, py - pr, px + pr, py + pr], fill=(236, 186, 72))
        gd.ellipse([px - pr * 0.45, py - pr * 0.45, px + pr * 0.45, py + pr * 0.45], fill=(176, 30, 52))
        ld.ellipse([px - pr, py - pr, px + pr, py + pr], outline=255, width=lw(6))
        ld.ellipse([px - pr * 0.45, py - pr * 0.45, px + pr * 0.45, py + pr * 0.45], outline=255, width=lw(3))
    ld.ellipse([cx - R, cy - R, cx + R, cy + R], outline=255, width=lw(16))
    ld.ellipse([cx - R * 1.06, cy - R * 1.06, cx + R * 1.06, cy + R * 1.06], outline=255, width=lw(5))

    d, _ = polar(cx, cy)
    inside = (d <= R)[..., None]
    tex = 0.78 + 0.44 * fbm(np.random.default_rng(3), 48 * R / 324, 4)
    win = arr(glass) * (0.5 + 0.7 * np.exp(-(d / R) ** 2 * 1.6))[..., None] * tex[..., None] * inside
    leadm = arr(lead.filter(ImageFilter.GaussianBlur(0.7 * R / 324)))[..., None] / 255
    return win, inside, leadm


# Cathedral light: the same window as the light outside changes. "day" is the original wallpaper, untouched.
#   nave: the wall gradient; glow: how bright the glass shines; tint: the color of the light through it;
#   rays/ray_tint/ray_mix: the light on the floor; fan: where the rays fall (the sun's side).
LIGHTS = {
    "dawn":  dict(nave=[(0, (28, 17, 38)), (0.6, (11, 8, 21)), (1, (4, 3, 9))], glow=0.95, tint=(1.10, 0.92, 0.98),
                  rays=0.22, ray_tint=(255, 168, 150), ray_mix=0.40, fan=(0.04, 0.58)),
    "morning": dict(nave=[(0, (24, 22, 44)), (0.6, (10, 10, 24)), (1, (3, 3, 10))], glow=1.02, tint=(1.04, 1.00, 0.94),
                  rays=0.26, ray_tint=(255, 226, 190), ray_mix=0.38, fan=(0.08, 0.58)),
    "golden": dict(nave=[(0, (40, 30, 12)), (0.6, (16, 12, 6)), (1, (5, 4, 2))], glow=1.20, tint=(1.26, 1.14, 0.52),
                  rays=0.36, ray_tint=(255, 206, 96), ray_mix=0.52, fan=(0.34, 0.58)),
    "dusk":  dict(nave=[(0, (32, 13, 16)), (0.6, (13, 6, 10)), (1, (4, 2, 4))], glow=1.05, tint=(1.18, 0.86, 0.66),
                  rays=0.28, ray_tint=(255, 128, 52), ray_mix=0.45, fan=(0.40, 0.58)),
    "night": dict(nave=[(0, (6, 8, 26)), (0.6, (3, 4, 13)), (1, (1, 1, 5))], glow=0.40, tint=(0.66, 0.80, 1.22),
                  rays=0.06, ray_tint=(150, 182, 255), ray_mix=0.65, fan=(0.15, 0.70)),
}


# Seasons: small touches through the year (summer is the plain art). Each light has its own version.
SEASONS = ("winter", "spring", "autumn")
LIGHT_LEVEL = {"day": 1.0, "dawn": 0.9, "morning": 0.97, "golden": 0.95, "dusk": 0.85, "night": 0.5}


def branch(seed, x0, y0, angle, length, leaf, depth=7):
    """A branch outside the window (a mask, 0..1, soft): twigs, and leaves or blossoms of size `leaf` px."""
    rng = random.Random(seed)
    layer = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(layer)

    def grow(x, y, a, L, w, depth):
        if depth == 0 or L < 8 * S:
            return
        x2, y2 = x + L * math.cos(a), y + L * math.sin(a)
        d.line([(x, y), (x2, y2)], fill=255, width=max(1, int(w)))
        if depth <= 4:
            for _ in range(rng.randint(2, 4)):
                t = rng.random()
                lx, ly = x + (x2 - x) * t, y + (y2 - y) * t
                r = rng.uniform(0.6, 1.2) * leaf * S
                d.ellipse([lx - r, ly - r * 0.62, lx + r, ly + r * 0.62], fill=255)
        for da in (rng.uniform(0.25, 0.6), -rng.uniform(0.25, 0.6)):
            grow(x2, y2, a + da + rng.uniform(-0.1, 0.1), L * rng.uniform(0.62, 0.78), w * 0.7, depth - 1)

    grow(x0, y0, angle, length, 14 * S, depth)
    return arr(layer.filter(ImageFilter.GaussianBlur(4.5 * S))) / 255


def drift(seed, n, colors, size, area, avoid):
    """Things drifting down through the light below the window: petals (spring) or leaves (autumn).
    Nearer ones are bigger and softer. RGBA float array. `avoid` = (cx, cy, r): keep off the glass."""
    rng = random.Random(seed)
    out = np.zeros((H, W, 4), np.float32)
    for depth, share in ((0.7, 0.55), (1.0, 0.3), (1.8, 0.15)):
        layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        d = ImageDraw.Draw(layer)
        placed = 0
        while placed < int(n * share):
            x, y = rng.uniform(*area[0]) * W, rng.uniform(*area[1]) * H
            if math.hypot(x - avoid[0], y - avoid[1]) < avoid[2]:
                continue
            placed += 1
            a = rng.uniform(0, math.pi)
            L = size * depth * rng.uniform(0.7, 1.3) * S
            w = L * rng.uniform(0.35, 0.55)
            pts = [(x + L * math.cos(t) * math.cos(a) - w * math.sin(t) * math.sin(a),
                    y + L * math.cos(t) * math.sin(a) + w * math.sin(t) * math.cos(a)) for t in np.linspace(0, 2 * math.pi, 18)]
            d.polygon(pts, fill=rng.choice(colors) + (int(rng.uniform(150, 235)),))
        layer = arr(layer.filter(ImageFilter.GaussianBlur((0.5 + (depth - 0.7) * 2.2) * S)))
        k = layer[..., 3:4] / 255
        out = out * (1 - k) + layer * k
    return out


def over(out, rgba, level):
    a = rgba[..., 3:4] / 255
    return out * (1 - a) + rgba[..., :3] * level * a


def frost_streaks(seed, cx, cy, R):
    """Ice crystals: short feathered strokes growing inward from the rim of the window."""
    rng = random.Random(seed)
    layer = Image.new("L", (W, H), 0)
    d = ImageDraw.Draw(layer)
    w = max(1, round(1.1 * S))
    for _ in range(int(900 * R / 324)):
        t = rng.uniform(0, 2 * math.pi)
        r0 = R * rng.uniform(0.8, 1.0)
        x, y = cx + r0 * math.cos(t), cy + r0 * math.sin(t)
        a = t + math.pi + rng.uniform(-0.7, 0.7)
        L = rng.uniform(8, 34) * S
        x2, y2 = x + L * math.cos(a), y + L * math.sin(a)
        d.line([(x, y), (x2, y2)], fill=rng.randint(120, 255), width=w)
        for f in (0.35, 0.65):
            bx, by = x + (x2 - x) * f, y + (y2 - y) * f
            for side in (0.75, -0.75):
                l2 = L * 0.3
                d.line([(bx, by), (bx + l2 * math.cos(a + side), by + l2 * math.sin(a + side))], fill=rng.randint(90, 200), width=w)
    return arr(layer.filter(ImageFilter.GaussianBlur(0.6 * S))) / 255


def season_touch(out, season, light, cx, cy, R, inside, leadm):
    level = LIGHT_LEVEL.get(light, 1.0)
    d, _ = polar(cx, cy)
    r = d / R
    ice = np.array([214, 228, 250], np.float32)
    if season == "winter":
        # Frost on the glass: thick at the rim, feathered inward, with ice crystals and a few sparkles. The heart stays clear.
        rng = np.random.default_rng(41)
        lead_near = arr(img(leadm[..., 0] * 255).filter(ImageFilter.GaussianBlur(6 * S))) / 255
        grow = np.clip((r - 0.7) / 0.3, 0, 1) ** 1.2 + lead_near * np.clip((r - 0.5) / 0.5, 0, 1) * 0.45
        amount = grow + (fbm(rng, 40, 5) - 0.5) * 0.7
        frost = np.clip((amount - 0.45) / 0.3, 0, 1) * (0.35 + 0.65 * fbm(rng, 6, 3))
        frost = np.clip(frost * 0.5 + frost_streaks(42, cx, cy, R) * np.clip((r - 0.62) / 0.3, 0, 1) * 0.55, 0, 0.8) * inside[..., 0]
        out = out * (1 - frost[..., None]) + ice * frost[..., None] * level
        out = out + starfield(43, 500, (235, 242, 255)) * np.clip(frost * 2, 0, 1)[..., None] * 0.7 * level
    elif season == "spring":
        # A blossoming branch's shadow on the glass, and petals drifting down through the light.
        shade = branch(52, cx + R * 1.3, cy - R * 1.1, math.pi - 0.75, R * 0.62, 8)
        out = out * (1 - shade[..., None] * 0.5 * inside)
        out = over(out, drift(53, 64, [(250, 206, 222), (255, 232, 238), (240, 180, 204)], 7,
                              ((0.24, 0.76), (0.5, 0.97)), (cx, cy, R * 1.12)), level)
    elif season == "autumn":
        # A branch's leaves in shadow on the glass, and leaves falling through the light.
        shade = branch(61, cx - R * 1.3, cy - R * 1.15, 0.7, R * 0.66, 14)
        out = out * (1 - shade[..., None] * 0.6 * inside)
        out = over(out, drift(62, 34, [(196, 92, 28), (168, 58, 26), (214, 150, 46), (128, 64, 30)], 12,
                              ((0.22, 0.78), (0.52, 0.97)), (cx, cy, R * 1.12)), level)
    return out


def stained_glass(light="day", season=None):
    L = LIGHTS.get(light)
    out = grad_v(L["nave"] if L else [(0, (12, 13, 30)), (0.6, (6, 7, 16)), (1, (3, 3, 8))])
    cx, cy, R = W * 0.5, H * 0.45, H * 0.36
    win, inside, leadm = rose_window(cx, cy, R)
    if L:
        win = win * L["glow"] * np.array(L["tint"], np.float32)
    rays = Image.new("RGB", (W, H))
    rd = ImageDraw.Draw(rays)
    f0, f1 = L["fan"] if L else (0.15, 0.7)
    for k in range(16):   # colored light falling from the window to the floor
        a = math.pi * (f0 + f1 * k / 15)
        x0, y0 = cx + R * 0.9 * math.cos(a), cy + R * 0.9 * math.sin(a)
        c = JEWELS[k % len(JEWELS)]
        if L:
            c = tuple(int(v * (1 - L["ray_mix"]) + t * L["ray_mix"]) for v, t in zip(c, L["ray_tint"]))
        rd.polygon([(x0 - 14 * S, y0), (x0 + 14 * S, y0), (x0 + (x0 - cx) * 1.6 + 60 * S, H), (x0 + (x0 - cx) * 1.6 - 60 * S, H)],
                   fill=c)
    out = out + arr(rays.filter(ImageFilter.GaussianBlur(30 * S))) * (L["rays"] if L else 0.16)
    out = out + bloom(img(win), (40, 130), (0.55, 0.45)) - win
    out = out * (1 - inside) + win * inside
    out = out * (1 - leadm * 0.94) + leadm * np.array([16, 14, 20])
    if season:
        out = season_touch(out, season, light, cx, cy, R, inside, leadm)
    return vignette(out, 0.7)


def stained_glass_emblem():
    R = W * 0.40
    win, inside, leadm = rose_window(W / 2, H / 2, R)
    d, _ = polar(W / 2, H / 2)
    glass = win * (1 - leadm * 0.94) + leadm * np.array([16, 14, 20])
    halo = np.exp(-np.clip(d / R - 1.06, 0, None) / 0.07)        # warm light around the stone ring
    alpha = np.where(d <= R * 1.065, 1.0, halo * 0.55)
    rgb = np.where((d <= R * 1.065)[..., None], glass, np.array([226, 170, 62], np.float32))
    return Image.fromarray(np.dstack([np.clip(rgb, 0, 255), alpha * 255]).astype(np.uint8), "RGBA")


# ── Eclipse: a black sun with a gold corona over a dark ridge ─────────────────
def lock_frames(outdir, size=320, fills=8, beams=16):
    """The living lock screen (hyprlock): the rose window filling with light from its heart outward
    (fill-00..), then a beam of light turning slowly around the glass (beam-00..). Drawn at twice the size."""
    setup(size * 2, size * 2)
    R = W * 0.40
    win, inside, leadm = rose_window(W / 2, H / 2, R)
    d, ang = polar(W / 2, H / 2)
    r = d / R

    def frame(glow, halo_gain):
        glass = win * glow[..., None] * (1 - leadm * 0.94) + leadm * np.array([16, 14, 20])
        halo = np.exp(-np.clip(r - 1.06, 0, None) / 0.07)
        alpha = np.where(r <= 1.065, 1.0, halo * 0.55 * halo_gain)
        rgb = np.where((r <= 1.065)[..., None], glass, np.array([226, 170, 62], np.float32))
        im = Image.fromarray(np.dstack([np.clip(rgb, 0, 255), np.clip(alpha, 0, 1) * 255]).astype(np.uint8), "RGBA")
        return im.resize((size, size), Image.Resampling.LANCZOS)

    out = Path(outdir)
    out.mkdir(parents=True, exist_ok=True)
    for k in range(fills):
        f = (k + 1) / fills
        lit = 1 / (1 + np.exp(-(f * 1.3 - r) / 0.07))          # light spreading from the heart
        frame(0.2 + 0.8 * lit, 0.25 + 0.75 * f).save(out / f"fill-{k:02d}.png", optimize=True)
    for j in range(beams):
        t = 2 * math.pi * j / beams
        da = np.angle(np.exp(1j * (ang - t)))
        beam = np.exp(-(da / 0.42) ** 2) * (0.3 + 0.7 * np.clip(r, 0, 1))
        frame(0.62 + 0.95 * beam, 1.0).save(out / f"beam-{j:02d}.png", optimize=True)


def corona(cx, cy, r, seed=11):
    nr = np.random.default_rng(seed)
    d, th = polar(cx, cy)
    u = d / r
    ang = np.zeros_like(th)
    for f, amp in [(3, 0.5), (5, 0.4), (11, 0.3), (23, 0.2), (47, 0.12), (89, 0.07)]:
        ang = ang + amp * (0.5 + 0.5 * np.sin(f * th + nr.uniform(0, 2 * np.pi)))
    ang = ang / ang.max()
    stretch = 1 + 1.6 * np.abs(np.cos(th - 0.25)) ** 4
    outer = np.where(u > 1, np.exp(-(u - 1) / (0.26 * stretch * (0.3 + ang))), 0)
    inner = np.where(u > 1, np.exp(-(u - 1) / 0.045), 0)
    I = np.clip(outer * 0.85 + inner, 0, 1.6)
    col = np.where((I < 0.5)[..., None], mix((120, 36, 14), (232, 168, 74), I / 0.5),
                   mix((232, 168, 74), (255, 244, 220), np.clip((I - 0.5) / 1.1, 0, 1)))
    light = col * np.clip(I, 0, 1)[..., None] * 1.1
    chrom = np.where((u > 0.995) & (u < 1.018), 1.0, 0.0)      # chromosphere and red prominences
    for a in nr.uniform(-np.pi, np.pi, 5):
        chrom = chrom + np.exp(-((th - a) / 0.03) ** 2) * np.exp(-((u - 1.03) / 0.02) ** 2)
    light = light + np.clip(chrom, 0, 1)[..., None] * np.array([230, 60, 70])
    fa = -0.75                                                   # diamond-ring flare
    fx, fy = cx + r * math.cos(fa), cy + r * math.sin(fa)
    fd, _ = polar(fx, fy)
    light = light + (np.exp(-(fd / (r * 0.074)) ** 2) * 255 + np.exp(-(fd / (r * 0.44)) ** 2) * 120)[..., None] * np.array([1.0, 0.95, 0.85])
    y, x = grid()
    streak = np.exp(-((y - fy) / (r * 0.0104)) ** 2) * np.exp(-np.abs(x - fx) / (r * 0.6))
    light = light + streak[..., None] * np.array([255, 220, 170]) * 0.6
    return light, u < 1


def eclipse():
    out = grad_v([(0, (8, 7, 12)), (1, (2, 2, 4))]) + starfield(5, 500, (200, 200, 220)) * 0.7
    light, disk = corona(W * 0.5, H * 0.42, H * 0.15)
    out = np.where(disk[..., None], np.array([3, 3, 5], np.float32), out + light)
    y, x = grid()
    xs = np.arange(W) / S
    ridge = H * 0.84 - (46 * np.sin(xs / 260 + 1) + 22 * np.sin(xs / 97) + 6 * np.sin(xs / 31 + 2)) * S
    out = out + np.exp(-np.clip(H * 0.84 - y, 0, None) / (90 * S))[..., None] * np.array([70, 34, 18])
    rim = np.exp(-np.abs(y - ridge[None, :]) / (2.5 * S)) * np.exp(-np.abs(xs * S - W * 0.5)[None, :] / (500 * S))
    out = np.where((y > ridge[None, :])[..., None], np.array([5, 4, 7], np.float32), out) + rim[..., None] * np.array([226, 160, 70]) * 0.9
    return vignette(out, 0.6)


def eclipse_emblem():
    light, disk = corona(W / 2, H / 2, W * 0.2)
    im = glow_rgba(light)
    a = arr(im)
    a[disk] = [3, 3, 5, 255]
    return Image.fromarray(a.astype(np.uint8), "RGBA")


# ── Neon cathedral: gothic arches in neon, receding into the dark ─────────────
MAGENTA, CYAN = np.array([255, 56, 168]), np.array([56, 226, 255])


def pointed_arch(vx, a, spring, floor, steps=40):
    rho = a * 1.3
    phi = math.acos((a - rho) / rho)
    left = [(vx - a + rho + rho * math.cos(math.pi - t * (math.pi - phi)), spring - rho * math.sin(math.pi - t * (math.pi - phi)))
            for t in np.linspace(0, 1, steps)]
    right = [(2 * vx - px, py) for px, py in reversed(left)]
    return [(vx - a, floor)] + left + right + [(vx + a, floor)]


def neon_cathedral():
    out = grad_v([(0, (20, 8, 34)), (0.5, (10, 4, 20)), (1, (4, 2, 8))])
    vx, vy = W * 0.5, H * 0.46
    lines, refl = Image.new("RGB", (W, H)), Image.new("RGB", (W, H))
    ld, rd = ImageDraw.Draw(lines), ImageDraw.Draw(refl)
    for k in range(10, -1, -1):
        s = 0.76 ** k
        c = tuple(int(v) for v in MAGENTA * (1 - k / 10) + CYAN * (k / 10))
        w = max(1, int((7 * s + 1) * S))
        floor = vy + 0.62 * H * s
        pts = pointed_arch(vx, 0.30 * W * s, vy - 0.02 * H * s, floor)
        ld.line(pts, fill=c, width=w, joint="curve")
        rd.line([(px, 2 * floor - py) for px, py in pts], fill=c, width=w, joint="curve")
    rr, ry = 0.05 * H, vy - 0.07 * H                              # rose window at the far end
    ld.ellipse([vx - rr, ry - rr, vx + rr, ry + rr], outline=tuple(CYAN), width=max(1, int(2 * S)))
    for k in range(8):
        a = 2 * math.pi * k / 8
        ld.line([vx, ry, vx + rr * math.cos(a), ry + rr * math.sin(a)], fill=tuple(CYAN), width=max(1, int(S)))
    for k in range(-14, 15):                                     # floor grid
        rd.line([vx, vy + 4 * S, vx + k * 140 * S, H], fill=(90, 20, 70), width=max(1, int(S)))
    for k in range(1, 18):
        y = vy + 4 * S + (H - vy) * (k / 17) ** 2.2
        rd.line([0, y, W, y], fill=(90, 20, 70), width=max(1, int(S)))
    floor_mask = np.zeros((H, W, 1), np.float32)
    floor_mask[int(vy + 4 * S):] = 1
    out = out + bloom(lines, (3, 10, 30), (1.0, 0.8, 0.55)) + arr(refl.filter(ImageFilter.GaussianBlur(2 * S))) * 0.35 * floor_mask
    d, _ = polar(vx, vy)
    out = out + np.exp(-(d / (0.35 * H)) ** 2)[..., None] * np.array([90, 30, 110]) * 0.6
    return vignette(out, 0.55)


def neon_emblem():
    layer = Image.new("RGB", (W, H))
    d = ImageDraw.Draw(layer)
    cx = W / 2
    d.line(pointed_arch(cx, W * 0.30, H * 0.56, H * 0.90), fill=tuple(MAGENTA), width=int(W * 0.022), joint="curve")
    d.line(pointed_arch(cx, W * 0.20, H * 0.60, H * 0.90), fill=(180, 120, 230), width=int(W * 0.014), joint="curve")
    rr, ry = W * 0.085, H * 0.47
    d.ellipse([cx - rr, ry - rr, cx + rr, ry + rr], outline=tuple(CYAN), width=int(W * 0.012))
    for k in range(8):
        a = 2 * math.pi * k / 8
        d.line([cx, ry, cx + rr * math.cos(a), ry + rr * math.sin(a)], fill=tuple(CYAN), width=int(W * 0.006))
    return glow_rgba(bloom(layer, (3, 10, 24), (0.9, 0.6, 0.4)))


# ── Astral: a violet nebula and a constellation halo ─────────────────────────
def constellation(hx, hy, hr, seed=4, width=1):
    r = random.Random(seed)
    j = hr / (0.17 * 900)
    pts = [(hx + hr * math.cos(a) + r.uniform(-8, 8) * j, hy + hr * 0.42 * math.sin(a) + r.uniform(-5, 5) * j)
           for a in np.linspace(0, 2 * math.pi, 12, endpoint=False)]
    layer = Image.new("RGB", (W, H))
    d = ImageDraw.Draw(layer)
    d.line(pts + [pts[0]], fill=(120, 100, 190), width=width)
    sr = 3 * j
    for px, py in pts:
        d.ellipse([px - sr, py - sr, px + sr, py + sr], fill=(246, 230, 190))
    cy2, cr = hy + hr * 0.9, 5 * j
    d.ellipse([hx - cr, cy2 - cr, hx + cr, cy2 + cr], fill=(255, 246, 220))
    return layer


def astral():
    rng = np.random.default_rng(21)
    n1, n2, n3 = fbm(rng, 320, 6), fbm(rng, 200, 6), fbm(rng, 90, 5)
    y, x = grid()
    band = np.exp(-((y - (0.85 * H - 0.6 * x * H / W)) / (0.30 * H)) ** 2)
    dens = (np.clip((n1 - 0.42) * 2.4, 0, 1) * 0.9 + 0.12) * band
    dust = 1 - 0.75 * np.clip((n3 - 0.52) * 5, 0, 1) * band
    col = mix((110, 50, 200), (40, 150, 170), np.clip((n2 - 0.35) * 2.5, 0, 1))
    col = mix(col, (210, 70, 150), np.clip((n3 - 0.6) * 4, 0, 1) * 0.6)
    out = np.array([10, 8, 24], np.float32) + col * (dens * dust)[..., None] * 1.15
    out = out + starfield(9, 1400, (230, 225, 255), big=14)
    out = out + bloom(constellation(W * 0.68, H * 0.36, H * 0.17, width=max(1, int(S))), (2, 8, 24), (0.9, 0.6, 0.4))
    return vignette(out, 0.5)


def astral_emblem():
    layer = constellation(W / 2, H * 0.42, W * 0.40, width=max(2, int(W * 0.006)))
    d = ImageDraw.Draw(layer)
    cx, cy, L = W / 2, H * 0.42 + W * 0.40 * 0.9, W * 0.09      # the guiding star gets cross spikes
    d.line([cx - L, cy, cx + L, cy], fill=(255, 240, 210), width=max(1, int(W * 0.004)))
    d.line([cx, cy - L, cx, cy + L], fill=(255, 240, 210), width=max(1, int(W * 0.004)))
    return glow_rgba(bloom(layer, (2, 6, 16), (0.9, 0.6, 0.4)))


THEMES = {
    "stained-glass": (stained_glass, stained_glass_emblem),
    "eclipse": (eclipse, eclipse_emblem),
    "neon-cathedral": (neon_cathedral, neon_emblem),
    "astral": (astral, astral_emblem),
}


def make_wallpaper(theme, out, w=3840, h=2160, light="day", season=None):
    setup(w, h)
    if season:
        pic = stained_glass(light, season)
    else:
        pic = THEMES[theme][0](light) if light != "day" else THEMES[theme][0]()
    img(pic).save(out, quality=92, optimize=True, progressive=True)


def make_emblem(theme, out, size=512):
    setup(size * 2, size * 2)   # drawn at twice the size, then scaled down for clean edges
    THEMES[theme][1]().resize((size, size), Image.Resampling.LANCZOS).save(out, optimize=True)


def main(argv):
    if len(argv) >= 2 and argv[0] == "all":
        for theme in THEMES:
            d = Path(argv[1]) / "usr/share/saintos/themes" / theme
            d.mkdir(parents=True, exist_ok=True)
            make_wallpaper(theme, d / "wallpaper.jpg")
            make_emblem(theme, d / "emblem.png")
            if theme == "stained-glass":
                for light in LIGHTS:
                    make_wallpaper(theme, d / f"wallpaper-{light}.jpg", light=light)
                for season in SEASONS:
                    for light in ("day",) + tuple(LIGHTS):
                        name = "wallpaper" + ("" if light == "day" else f"-{light}") + f"-{season}.jpg"
                        make_wallpaper(theme, d / name, light=light, season=season)
            print("wrote", d)
    elif len(argv) >= 4 and argv[0] == "season" and argv[1] in SEASONS and argv[2] in ("day",) + tuple(LIGHTS):
        make_wallpaper("stained-glass", argv[3], *(int(v) for v in argv[4:6]), light=argv[2], season=argv[1])
    elif len(argv) >= 2 and argv[0] == "lock":
        lock_frames(argv[1])
    elif len(argv) >= 3 and argv[0] == "light" and argv[1] in LIGHTS:
        make_wallpaper("stained-glass", argv[2], *(int(v) for v in argv[3:5]), light=argv[1])
    elif len(argv) >= 3 and argv[0] == "wallpaper" and argv[1] in THEMES:
        make_wallpaper(argv[1], argv[2], *(int(v) for v in argv[3:5]))
    elif len(argv) >= 3 and argv[0] == "emblem" and argv[1] in THEMES:
        make_emblem(argv[1], argv[2], *(int(v) for v in argv[3:4]))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
