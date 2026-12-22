"""Generate the SaintOS theme art: wallpapers for the Angelic and Dark Angelic themes, and the SaintOS emblem.

Usage:
    python make-angel-art.py wallpaper dark-angelic out.jpg [width height]
    python make-angel-art.py wallpaper angelic out.jpg [width height]
    python make-angel-art.py emblem dark-angelic out.png [size]
    python make-angel-art.py emblem angelic out.png [size]

Needs Pillow and NumPy. Same output every run (fixed random seeds). Everything is drawn here; no outside images.
"""
import math
import random
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

# ── Palettes ─────────────────────────────────────────────────────────────
THEMES = {
    "dark-angelic": {
        "sky": [(0.0, (20, 14, 34)), (0.45, (12, 9, 20)), (1.0, (4, 3, 7))],
        "haze": (60, 18, 40),          # crimson-violet smoke
        "rays": (226, 184, 87),        # dim gold shafts
        "ray_strength": 0.10,
        "halo": (240, 200, 110),
        "halo_glow": (226, 150, 60),
        "halo_broken": True,
        "feather": [(11, 9, 16), (20, 16, 28)],
        "feather_edge": (226, 184, 87),
        "feather_edge_alpha": (50, 110),
        "feather_line": (64, 52, 86),   # inner feather lines: dim violet sheen; the gold is only the rim
        "rachis_alpha": 45,
        "wing_shade": 0.55,            # darker toward the wing tips
        "particles": [(224, 64, 90), (246, 217, 138), (179, 32, 58)],
        "falling_feathers": (14, 11, 20),
        "vignette": 0.85,
        "clouds": None,
    },
    "angelic": {
        "sky": [(0.0, (196, 216, 238)), (0.38, (240, 236, 228)), (0.62, (252, 244, 226)), (1.0, (236, 214, 170))],
        "haze": (255, 250, 238),
        "rays": (255, 238, 196),
        "ray_strength": 0.60,
        "halo": (212, 158, 56),
        "halo_glow": (255, 222, 150),
        "halo_broken": False,
        "feather": [(255, 252, 246), (244, 238, 226)],
        "feather_edge": (200, 158, 70),
        "feather_edge_alpha": (60, 130),
        "rachis_alpha": 70,
        "wing_shade": 0.18,
        "particles": [(255, 250, 230), (255, 226, 150), (210, 228, 250)],
        "falling_feathers": (252, 248, 240),
        "vignette": 0.25,
        "clouds": (255, 253, 248),
    },
}


def lerp(a, b, t):
    return a + (b - a) * t


def gradient(h, w, stops, center_x=0.5):
    """Vertical gradient with a slight radial lift around the top center."""
    ys = np.linspace(0, 1, h, dtype=np.float32)[:, None]
    img = np.zeros((h, w, 3), np.float32)
    for (t0, c0), (t1, c1) in zip(stops, stops[1:]):
        m = (ys >= t0) & (ys <= t1)
        f = np.clip((ys - t0) / max(t1 - t0, 1e-6), 0, 1)
        for ch in range(3):
            col = lerp(c0[ch], c1[ch], f) / 255.0
            img[..., ch] = np.where(m, col, img[..., ch])
    return img


def fbm(h, w, seed, octaves=6, base=4):
    """Fractal value noise in 0..1 built by upscaling random grids."""
    rng = np.random.default_rng(seed)
    acc = np.zeros((h, w), np.float32)
    amp, total = 1.0, 0.0
    for o in range(octaves):
        gw, gh = base * 2 ** o + 1, max(2, int((base * 2 ** o) * h / w) + 1)
        grid = (rng.random((gh, gw)) * 255).astype(np.uint8)
        layer = np.asarray(Image.fromarray(grid).resize((w, h), Image.BICUBIC), np.float32) / 255.0
        acc += layer * amp
        total += amp
        amp *= 0.5
    return acc / total


def radial(h, w, cx, cy, rx, ry):
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    return np.sqrt(((xx - cx) / rx) ** 2 + ((yy - cy) / ry) ** 2)


def add_glow(img, layer_rgba, radii_alphas):
    """Additive bloom: blur an RGBA layer at several radii and add it."""
    for radius, alpha in radii_alphas:
        blurred = layer_rgba.filter(ImageFilter.GaussianBlur(radius)) if radius else layer_rgba
        arr = np.asarray(blurred, np.float32) / 255.0
        img += arr[..., :3] * arr[..., 3:4] * alpha
    return img


def over(img, layer_rgba):
    arr = np.asarray(layer_rgba, np.float32) / 255.0
    a = arr[..., 3:4]
    return img * (1 - a) + arr[..., :3] * a


# ── Wings ────────────────────────────────────────────────────────────────
def bezier(p0, p1, p2, t):
    return ((1 - t) ** 2 * p0[0] + 2 * (1 - t) * t * p1[0] + t * t * p2[0],
            (1 - t) ** 2 * p0[1] + 2 * (1 - t) * t * p1[1] + t * t * p2[1])


def feather_poly(base, angle_deg, length, width, bend, n=18):
    """A long teardrop feather from `base`, pointing at `angle_deg` (0 = right, 90 = down)."""
    a = math.radians(angle_deg)
    d = (math.cos(a), math.sin(a))
    p = (-d[1], d[0])
    left, right, spine = [], [], []
    for i in range(n + 1):
        t = i / n
        half = width * (math.sin(math.pi * min(1.0, t ** 0.75)) ** 0.9) * (1 - 0.35 * t)
        off = bend * length * t * t
        cx = base[0] + d[0] * length * t + p[0] * off
        cy = base[1] + d[1] * length * t + p[1] * off
        spine.append((cx, cy))
        left.append((cx + p[0] * half, cy + p[1] * half))
        right.append((cx - p[0] * half, cy - p[1] * half))
    return left + right[::-1], spine


def draw_wings(size, cx, cy, scale, pal, seed):
    """Two spread wings drawn on a transparent layer, 2x supersampled."""
    W, H = size
    ss = 2
    layer = Image.new("RGBA", (W * ss, H * ss), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    rng = random.Random(seed)
    s = scale * ss
    fx0, fx1 = pal["feather"]
    ea0, ea1 = pal["feather_edge_alpha"]
    edge = pal.get("feather_line", pal["feather_edge"])

    feathers = []  # (z, side, base, angle, length, width, bend, shade)
    for side in (1, -1):
        S = (cx * ss + side * 0.02 * s, cy * ss + 0.04 * s)
        C = (cx * ss + side * 0.30 * s, cy * ss - 0.50 * s)
        E = (cx * ss + side * 0.92 * s, cy * ss - 0.40 * s)

        def place(t0, t1, count, ang0, ang1, len0, len1, wid, z, jitter=3.0):
            for i in range(count):
                u = i / max(count - 1, 1)
                t = lerp(t0, t1, u)
                bx, by = bezier(S, C, E, t)
                ang = lerp(ang0, ang1, u) + rng.uniform(-jitter, jitter)
                ln = lerp(len0, len1, u) * s * rng.uniform(0.94, 1.04)
                if side < 0:
                    ang = 180 - ang
                feathers.append((z + u * 0.01, side, (bx, by), ang, ln, wid * s, 0.06 * side * -1, 1 - u))

        # Back to front: primaries (out at the tip), secondaries (hanging), two covert rows, small marginals.
        place(0.62, 1.00, 13, 78, 8, 0.62, 0.50, 0.040, 0)
        place(0.04, 0.62, 15, 100, 80, 0.52, 0.62, 0.042, 1)
        place(0.06, 0.96, 17, 92, 30, 0.30, 0.26, 0.032, 2)
        place(0.04, 0.92, 19, 88, 40, 0.16, 0.13, 0.026, 3, jitter=5)
        place(0.03, 0.88, 22, 80, 50, 0.075, 0.06, 0.020, 4, jitter=8)

    feathers.sort(key=lambda f: f[0])
    for z, side, base, ang, ln, wid, bend, shade in feathers:
        poly, spine = feather_poly(base, ang, ln, wid, bend)
        k = rng.random()
        fill = tuple(int(lerp(a, b, k)) for a, b in zip(fx0, fx1)) + (255,)
        draw.polygon(poly, fill=fill)
        ea = int(lerp(ea0, ea1, rng.random()))
        draw.line(poly + [poly[0]], fill=edge + (ea,), width=max(1, int(1.6 * ss)))
        draw.line(spine[: int(len(spine) * 0.85)], fill=edge + (pal["rachis_alpha"],), width=max(1, int(1.0 * ss)))
    return layer.resize((W, H), Image.LANCZOS)


def shade_wings(wings, cx, cy, scale, strength):
    """Darken the wing layer away from the halo (light comes from above the center)."""
    arr = np.asarray(wings, np.float32)
    h, w = arr.shape[:2]
    r = radial(h, w, cx, cy - 0.45 * scale, 1.25 * scale, 1.0 * scale)
    f = 1 - strength * np.clip(r - 0.25, 0, 1)
    arr[..., :3] *= f[..., None]
    return Image.fromarray(np.clip(arr, 0, 255).astype(np.uint8), "RGBA")


# ── Halo ─────────────────────────────────────────────────────────────────
def halo_layer(size, cx, cy, rx, ry, thick, color, broken, seed):
    W, H = size
    ss = 2
    layer = Image.new("RGBA", (W * ss, H * ss), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    box = [(cx - rx) * ss, (cy - ry) * ss, (cx + rx) * ss, (cy + ry) * ss]
    rng = random.Random(seed)
    if not broken:
        d.ellipse(box, outline=color + (255,), width=int(thick * ss))
    else:
        # A cracked halo: arcs with gaps, plus shards drifting out of the gaps.
        gaps = [(18, 34), (152, 160), (238, 262), (300, 306)]
        start = 0
        for g0, g1 in gaps + [(360, 360)]:
            if g0 > start:
                d.arc(box, start, g0, fill=color + (255,), width=int(thick * ss))
            start = g1
        for g0, g1 in gaps:
            for _ in range(2):
                a0 = rng.uniform(g0, g1 - 4)
                span = rng.uniform(3, min(9, g1 - a0))
                drift = rng.uniform(1.05, 1.16)
                dy = rng.uniform(0.1, 0.7) * ry
                sbox = [(cx - rx * drift) * ss, (cy - ry * drift + dy) * ss, (cx + rx * drift) * ss, (cy + ry * drift + dy) * ss]
                d.arc(sbox, a0, a0 + span, fill=color + (235,), width=int(thick * 0.85 * ss))
    return layer.resize((W, H), Image.LANCZOS)


def rays_layer(size, cx, cy, color, seed, count=26):
    W, H = size
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(seed)
    reach = math.hypot(W, H)
    for _ in range(count):
        a = math.radians(rng.uniform(15, 165))
        spread = math.radians(rng.uniform(0.8, 3.2))
        alpha = int(rng.uniform(40, 140))
        p1 = (cx + math.cos(a - spread) * reach, cy + math.sin(a - spread) * reach)
        p2 = (cx + math.cos(a + spread) * reach, cy + math.sin(a + spread) * reach)
        d.polygon([(cx, cy), p1, p2], fill=color + (alpha,))
    layer = layer.filter(ImageFilter.GaussianBlur(W / 160))
    # Fade with distance from the source.
    arr = np.asarray(layer, np.float32)
    r = radial(H, W, cx, cy, W * 0.55, H * 0.75)
    arr[..., 3] *= np.clip(1.0 - r, 0, 1) ** 1.4
    return Image.fromarray(arr.astype(np.uint8), "RGBA")


def particles_layer(size, colors, seed, count, rmin, rmax, region=None):
    W, H = size
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(seed)
    for _ in range(count):
        x = rng.uniform(0, W) if not region else rng.uniform(region[0], region[2])
        y = rng.uniform(0, H) if not region else rng.uniform(region[1], region[3])
        r = rng.uniform(rmin, rmax) * (W / 3840)
        c = rng.choice(colors)
        d.ellipse([x - r, y - r, x + r, y + r], fill=c + (int(rng.uniform(90, 255)),))
    return layer


def falling_feathers(size, color, edge, seed, count):
    W, H = size
    layer = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    rng = random.Random(seed)
    for _ in range(count):
        x, y = rng.uniform(0.05, 0.95) * W, rng.uniform(0.45, 0.98) * H
        ln = rng.uniform(0.018, 0.04) * W
        poly, spine = feather_poly((x, y), rng.uniform(0, 360), ln, ln * 0.16, rng.uniform(-0.15, 0.15))
        d.polygon(poly, fill=color + (230,))
        d.line(poly + [poly[0]], fill=edge + (120,), width=max(1, int(W / 2400)))
    return layer


# ── Compositions ─────────────────────────────────────────────────────────
def wallpaper(theme, W, H):
    pal = THEMES[theme]
    size = (W, H)
    cx, cy = W / 2, H * 0.50
    scale = H * 0.50
    halo_cy = cy - 0.62 * scale
    img = gradient(H, W, pal["sky"])

    # Glow around the halo and smoke or clouds.
    lift = np.clip(1 - radial(H, W, cx, halo_cy, W * 0.42, H * 0.55), 0, 1) ** 1.6
    img += np.array(pal["halo_glow"], np.float32)[None, None, :] / 255.0 * lift[..., None] * (0.20 if theme == "dark-angelic" else 0.10)
    smoke = fbm(H, W, 7, octaves=7)
    if pal["clouds"]:
        band = np.clip((np.linspace(0, 1, H)[:, None] - 0.55) / 0.45, 0, 1) ** 1.2
        clouds = np.clip((smoke - 0.42) * 2.4, 0, 1) * band
        img = img * (1 - clouds[..., None] * 0.85) + np.array(pal["clouds"], np.float32) / 255.0 * clouds[..., None] * 0.85
    else:
        haze = np.clip((smoke - 0.45) * 2.0, 0, 1) ** 1.5 * np.clip(np.linspace(0.3, 1.0, H)[:, None], 0, 1)
        img += np.array(pal["haze"], np.float32) / 255.0 * haze[..., None] * 0.55

    img = add_glow(img, rays_layer(size, cx, halo_cy, pal["rays"], 11), [(0, pal["ray_strength"])])

    yy, xx = np.mgrid[0:H, 0:W].astype(np.float32)
    beam = np.exp(-((xx - cx) / (W * (0.010 if theme == "dark-angelic" else 0.004))) ** 2) * np.clip((yy - halo_cy) / (0.9 * scale), 0, 1) ** 0.6
    beam *= np.clip(1 - (yy - cy) / (0.55 * scale), 0, 1) * (yy > halo_cy)
    img += np.array(pal["halo"], np.float32) / 255.0 * beam[..., None] * (0.16 if theme == "dark-angelic" else 0.35)
    if theme == "dark-angelic":
        under = np.clip(1 - radial(H, W, cx, H * 1.02, W * 0.55, H * 0.42), 0, 1) ** 1.8
        img += np.array([0.50, 0.07, 0.15], np.float32) * under[..., None] * 0.55
    wings = draw_wings(size, cx, cy, scale, pal, seed=3)
    wings = shade_wings(wings, cx, cy, scale, pal["wing_shade"])
    if theme == "angelic":
        shadow = wings.filter(ImageFilter.GaussianBlur(W / 300))
        sh = np.asarray(shadow, np.float32) / 255.0
        img = img * (1 - sh[..., 3:4] * 0.22) + np.array([0.55, 0.62, 0.75]) * sh[..., 3:4] * 0.22
    img = over(img, wings)
    rim = wings.filter(ImageFilter.GaussianBlur(W / 900))
    rim_arr = np.asarray(rim, np.float32) / 255.0
    edge_glow = np.clip(rim_arr[..., 3:4] - np.asarray(wings, np.float32)[..., 3:4] / 255.0, 0, 1)
    img += np.array(pal["feather_edge"], np.float32) / 255.0 * edge_glow * (1.3 if theme == "dark-angelic" else 0.5)

    rx, ry = 0.28 * scale, 0.085 * scale
    halo = halo_layer(size, cx, halo_cy, rx, ry, W / 520, pal["halo"], pal["halo_broken"], seed=5)
    img = add_glow(img, halo, [(W / 60, 0.55), (W / 180, 0.8), (W / 700, 0.9), (0, 1.0)])

    if theme == "dark-angelic":
        embers = particles_layer(size, pal["particles"], 21, 260, 1.2, 4.0)
        img = add_glow(img, embers, [(W / 500, 0.9), (0, 0.8)])
        img = over(img, falling_feathers(size, pal["falling_feathers"], pal["feather_edge"], 31, 9))
    else:
        motes = particles_layer(size, pal["particles"], 21, 180, 2.0, 9.0)
        img = add_glow(img, motes, [(W / 220, 0.7), (W / 900, 0.6)])
        img = over(img, falling_feathers(size, pal["falling_feathers"], pal["feather_edge"], 31, 7))

    v = np.clip(radial(H, W, cx, H * 0.48, W * 0.75, H * 0.85), 0, 1.6)
    img *= 1 - pal["vignette"] * np.clip(v - 0.55, 0, 1)[..., None] ** 1.5
    img += (np.random.default_rng(1).random((H, W, 1), np.float32) - 0.5) / 255.0 * 3  # dither against banding
    return Image.fromarray((np.clip(img, 0, 1) * 255).astype(np.uint8), "RGB")


def emblem(theme, size):
    """Halo over spread wings on a transparent background (boot splash, lock screen, README)."""
    pal = THEMES[theme]
    W = H = size
    cx, cy = W / 2, H * 0.56
    scale = W * 0.33
    img = np.zeros((H, W, 3), np.float32)
    alpha = np.zeros((H, W), np.float32)
    wings = draw_wings((W, H), cx, cy, scale * 0.95, pal, seed=3)
    wa = np.asarray(wings, np.float32) / 255.0
    img = img * (1 - wa[..., 3:4]) + wa[..., :3] * wa[..., 3:4]
    alpha = np.maximum(alpha, wa[..., 3])
    # Rim light around the wing silhouette, so dark wings read on a dark background.
    rim = np.asarray(wings.filter(ImageFilter.GaussianBlur(W / 160)), np.float32)[..., 3] / 255.0
    edge_glow = np.clip(rim - wa[..., 3], 0, 1) * 1.6
    img += np.array(pal["feather_edge"], np.float32)[None, None, :] / 255.0 * edge_glow[..., None]
    alpha = np.maximum(alpha, np.clip(edge_glow, 0, 1))
    halo = halo_layer((W, H), cx, cy - 0.62 * scale, 0.27 * scale, 0.08 * scale, W / 90, pal["halo"], pal["halo_broken"], seed=5)
    for radius, k in [(W / 40, 0.7), (W / 160, 0.9), (0, 1.0)]:
        hb = halo.filter(ImageFilter.GaussianBlur(radius)) if radius else halo
        ha = np.asarray(hb, np.float32) / 255.0
        img += ha[..., :3] * ha[..., 3:4] * k
        alpha = np.maximum(alpha, ha[..., 3] * k)
    out = np.dstack([np.clip(img, 0, 1), np.clip(alpha, 0, 1)])
    return Image.fromarray((out * 255).astype(np.uint8), "RGBA")


if __name__ == "__main__":
    kind, theme, out = sys.argv[1], sys.argv[2], sys.argv[3]
    if theme not in THEMES:
        sys.exit(f"Unknown theme {theme}; choose from {', '.join(THEMES)}")
    if kind == "wallpaper":
        w = int(sys.argv[4]) if len(sys.argv) > 4 else 3840
        h = int(sys.argv[5]) if len(sys.argv) > 5 else 2160
        im = wallpaper(theme, w, h)
        im.save(out, quality=92, optimize=True) if out.lower().endswith((".jpg", ".jpeg")) else im.save(out, optimize=True)
    elif kind == "emblem":
        emblem(theme, int(sys.argv[4]) if len(sys.argv) > 4 else 1024).save(out, optimize=True)
    else:
        sys.exit("First argument must be wallpaper or emblem")
