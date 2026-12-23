#!/usr/bin/env python3
"""Make the SaintOS boot splash (Plymouth "two-step" theme) from the emblem art.

    python3 tools/make-splash.py          (from the aerynos/ folder; needs Pillow)

While the system boots, the window fills with light from its heart outward as boot goes on (progress-NNNN.png,
which two-step picks by how far the boot has got), like the lock screen when it locks. At shutdown and reboot,
when Plymouth can't know how far along it is, the light breathes through the window instead (throbber-NNNN.png).

two-step is the Plymouth engine aerynOS's own kernel initrd already carries, so the theme is only images
and a .plymouth file: no plugin binary that could fall out of step with Plymouth updates.
Writes into rootfs/usr/share/plymouth/themes/saintos/.
"""
import math
import pathlib
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = pathlib.Path(__file__).resolve().parent.parent
EMBLEM = ROOT / "rootfs/usr/share/saintos/themes/stained-glass/emblem.png"   # from assets/make-theme-art.py
OUT = ROOT / "rootfs/usr/share/plymouth/themes/saintos"

SIZE = 400           # emblem size in pixels (37% of a 1080-line screen; HiDPI screens get it scaled 2x)
FRAMES = 24          # one breath of light through the window; Plymouth plays the loop over 2 s whatever the count
FILL_FRAMES = 20     # the window filling with light while it boots
GOLD = (226, 170, 62)   # the Stained Glass accent

def glow_layer(size):
    """Gold light spilling round the rose window's stone ring (the window fills 80% of the emblem), with a faint aura."""
    def blob(r, alpha, blur):
        im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        c = size / 2
        ImageDraw.Draw(im).ellipse([c - r, c - r, c + r, c + r], fill=GOLD + (alpha,))
        return im.filter(ImageFilter.GaussianBlur(blur))
    aura = blob(size * 0.46, 50, size * 0.035)
    core = blob(size * 0.43, 130, size * 0.02)
    return Image.alpha_composite(aura, core)

def lit(emblem, k):
    """The window with light behind it at strength k (0..1): the glass brightens, the stone stays dark."""
    r, g, b, a = emblem.split()
    f = 0.72 + 0.28 * k
    return Image.merge("RGBA", [ch.point(lambda v: min(255, int(v * f))) for ch in (r, g, b)] + [a])

def filling(emblem, glow, f):
    """The window with light spreading from its heart out to radius f (0..1 of the window), its halo growing with it."""
    n = emblem.size[0]
    y, x = np.mgrid[0:n, 0:n].astype(np.float32)
    r = np.hypot(x - n / 2, y - n / 2) / (n * 0.40)                # 1.0 at the window's edge (80% of the emblem)
    lit_k = 1 / (1 + np.exp(-(f * 1.3 - r) / 0.07))
    a = np.asarray(emblem, np.float32)
    k = (0.22 + 0.78 * lit_k) * (0.72 + 0.28 * f)
    rgb = np.clip(a[..., :3] * k[..., None], 0, 255)
    out = Image.fromarray(np.dstack([rgb, a[..., 3]]).astype(np.uint8), "RGBA")
    g = glow.copy()
    g.putalpha(glow.getchannel("A").point(lambda v: int(v * f ** 1.5)))
    return Image.alpha_composite(g, out)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for old in list(OUT.glob("throbber-*.png")) + list(OUT.glob("animation-*.png")) + list(OUT.glob("progress-*.png")) + [OUT / n for n in
            ("saintos.script", "glow.png", "track.png", "fill.png", "emblem.png")]:
        old.unlink(missing_ok=True)

    emblem = Image.open(EMBLEM).convert("RGBA").resize((SIZE, SIZE), Image.LANCZOS)
    glow = glow_layer(SIZE)
    ga = glow.getchannel("A")
    for i in range(FRAMES):
        k = 0.30 + 0.70 * (0.5 - 0.5 * math.cos(2 * math.pi * i / FRAMES))   # dim -> bright -> dim
        g = glow.copy()
        g.putalpha(ga.point(lambda a: int(a * k)))
        frame = Image.alpha_composite(g, lit(emblem, k))
        frame.save(OUT / f"throbber-{i + 1:04d}.png", optimize=True)
        if i == FRAMES // 2:
            # two-step treats throbber- frames as the end animation when no animation- frames exist (and
            # then shows no throbber at all), so give it one: the window at full light.
            frame.save(OUT / "animation-0001.png", optimize=True)

    for i in range(FILL_FRAMES):
        f = (i + 1) / FILL_FRAMES
        filling(emblem, glow, f).save(OUT / f"progress-{i + 1:04d}.png", optimize=True)

    # Password dialog: a dark panel with a thin gold edge, and a small rose window as the lock icon.
    box = Image.new("RGBA", (440, 120), (0, 0, 0, 0))
    ImageDraw.Draw(box).rounded_rectangle([0, 0, 439, 119], radius=14, fill=(12, 13, 28, 235),
                                          outline=GOLD + (150,), width=2)
    box.save(OUT / "box.png", optimize=True)
    lock = Image.new("RGBA", (40, 40), (0, 0, 0, 0))
    ld = ImageDraw.Draw(lock)
    ld.ellipse([6, 6, 34, 34], outline=GOLD + (255,), width=3)
    for a in range(4):
        x, y = 20 + 12 * math.cos(a * math.pi / 4), 20 + 12 * math.sin(a * math.pi / 4)
        ld.line([40 - x, 40 - y, x, y], fill=GOLD + (255,), width=2)
    lock = Image.alpha_composite(lock.filter(ImageFilter.GaussianBlur(2)), lock)
    lock.save(OUT / "lock.png", optimize=True)
    total = sum(p.stat().st_size for p in OUT.iterdir())
    print(f"wrote {FRAMES} breathing and {FILL_FRAMES} filling frames, box, lock; theme folder is {total // 1024} KiB")

if __name__ == "__main__":
    main()
