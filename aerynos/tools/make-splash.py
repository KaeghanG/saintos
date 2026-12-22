#!/usr/bin/env python3
"""Make the SaintOS boot splash (Plymouth "two-step" theme) from the emblem art.

    python3 tools/make-splash.py          (from the aerynos/ folder; needs Pillow)

two-step is the Plymouth engine aerynOS's own kernel initrd already carries, so the theme is only images
and a .plymouth file: no plugin binary that could fall out of step with Plymouth updates.
Writes into rootfs/usr/share/plymouth/themes/saintos/.
"""
import math
import pathlib
from PIL import Image, ImageDraw, ImageFilter

ROOT = pathlib.Path(__file__).resolve().parent.parent
EMBLEM = ROOT / "rootfs/usr/share/saintos/emblem/dark-angelic.png"
OUT = ROOT / "rootfs/usr/share/plymouth/themes/saintos"

SIZE = 432           # emblem size in pixels (40% of a 1080-line screen; HiDPI screens get it scaled 2x)
FRAMES = 40          # one breath of the halo glow, as a loop
GOLD = (226, 184, 87)

def glow_layer(size):
    """Gold light hugging the halo ring (it sits a third of the way down the emblem), with a faint aura."""
    def blob(cx, cy, rx, ry, alpha, blur):
        im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        ImageDraw.Draw(im).ellipse([cx - rx, cy - ry, cx + rx, cy + ry], fill=GOLD + (alpha,))
        return im.filter(ImageFilter.GaussianBlur(blur))
    cx, cy = size * 0.5, size * 0.356
    aura = blob(cx, cy, size * 0.26, size * 0.12, 40, size * 0.07)
    core = blob(cx, cy, size * 0.12, size * 0.045, 140, size * 0.03)
    return Image.alpha_composite(aura, core)

def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for old in list(OUT.glob("throbber-*.png")) + list(OUT.glob("animation-*.png")) + [OUT / n for n in
            ("saintos.script", "glow.png", "track.png", "fill.png", "emblem.png")]:
        old.unlink(missing_ok=True)

    emblem = Image.open(EMBLEM).convert("RGBA").resize((SIZE, SIZE), Image.LANCZOS)
    glow = glow_layer(SIZE)
    ga = glow.getchannel("A")
    for i in range(FRAMES):
        k = 0.30 + 0.70 * (0.5 - 0.5 * math.cos(2 * math.pi * i / FRAMES))   # dim -> bright -> dim
        g = glow.copy()
        g.putalpha(ga.point(lambda a: int(a * k)))
        frame = Image.alpha_composite(g, emblem)
        frame.save(OUT / f"throbber-{i + 1:04d}.png", optimize=True)
        if i == FRAMES // 2:
            # two-step treats throbber- frames as the end animation when no animation- frames exist (and
            # then shows no throbber at all), so give it one: the halo at full glow.
            frame.save(OUT / "animation-0001.png", optimize=True)

    # Password dialog: a dark panel with a thin gold edge, and a small halo as the lock icon.
    box = Image.new("RGBA", (440, 120), (0, 0, 0, 0))
    ImageDraw.Draw(box).rounded_rectangle([0, 0, 439, 119], radius=14, fill=(16, 14, 22, 235),
                                          outline=GOLD + (150,), width=2)
    box.save(OUT / "box.png", optimize=True)
    lock = Image.new("RGBA", (40, 40), (0, 0, 0, 0))
    ld = ImageDraw.Draw(lock)
    ld.ellipse([4, 12, 36, 28], outline=GOLD + (255,), width=3)
    lock = Image.alpha_composite(lock.filter(ImageFilter.GaussianBlur(2)), lock)
    lock.save(OUT / "lock.png", optimize=True)
    total = sum(p.stat().st_size for p in OUT.iterdir())
    print(f"wrote {FRAMES} frames, box, lock; theme folder is {total // 1024} KiB")

if __name__ == "__main__":
    main()
