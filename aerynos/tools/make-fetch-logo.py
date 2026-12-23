"""Draw the SaintOS fetch logo: a rose window in truecolor half-block pixel art, colored by the theme.

Usage:
    python make-fetch-logo.py TEMPLATE            write the logo into the fastfetch template (between its markers)
    python make-fetch-logo.py --preview OUT.png   a picture of it in Stained Glass's colors

Every color is a theme placeholder (@ACCENT_ANSI@ for the foreground, @ACCENT_BG@ for the background), so
`saintctl theme` recolors it for each theme and each Cathedral light. Each character cell holds two square pixels:
an upper half block in the top pixel's color over the bottom pixel's color.
"""
import json
import math
import sys

SIZE = 40   # pixels across and down: 40 columns by 20 rows of text


def pane_color(px, py):
    """The theme color key of one pixel, or None for clear (the lead between panes, and outside)."""
    c = (SIZE - 1) / 2
    dx, dy = px - c, py - c
    R = SIZE / 2 - 0.3
    d = math.hypot(dx, dy) / R
    a = math.atan2(dy, dx) % (2 * math.pi)
    if d > 1.0:
        return None
    if d > 0.89:
        return "ACCENT"                       # the gold outer ring
    if d > 0.84:
        return None
    if d <= 0.24:
        return "ACCENT_BRIGHT"                # the light at the heart
    if d <= 0.29:
        return None

    def lead(n, offset):                      # on a line between two of n panes? and which pane
        step = 2 * math.pi / n
        k = ((a - offset) % (2 * math.pi)) / step
        da = abs(k - round(k)) * step
        return d * R * math.sin(da) < 0.55, int(math.floor(k)) % n

    if d <= 0.55:                             # inner ring: 8 panes, ruby and sapphire
        on, i = lead(8, -math.pi / 2)
        return None if on else ("SECOND" if i % 2 == 0 else "C4")
    if d <= 0.60:
        return "ACCENT"                       # gold tracery between the rings
    off = -math.pi / 2 + math.pi / 16
    on, i = lead(16, off)                     # outer ring: 16 panes
    if on:
        return None
    mid = off + (i + 0.5) * 2 * math.pi / 16
    rx, ry = c + 0.72 * R * math.cos(mid), c + 0.72 * R * math.sin(mid)
    if i % 2 == 0 and math.hypot(px - rx, py - ry) < 1.7:
        return "ACCENT"                       # gold roundels
    return ["C4", "SECOND_BRIGHT", "C12", "C5", "C4", "SECOND", "C12", "C2"][i % 8]


def grid():
    return [[pane_color(x, y) for x in range(SIZE)] for y in range(SIZE)]


def logo_text():
    g = grid()
    esc = "\x1b["
    lines = []
    for r in range(0, SIZE, 2):
        out = []
        for t, b in zip(g[r], g[r + 1]):
            if t is None and b is None:
                out.append(esc + "0m ")
            elif t == b:
                out.append(f"{esc}0;@{t}_ANSI@m\u2588")
            elif b is None:
                out.append(f"{esc}0;@{t}_ANSI@m\u2580")
            elif t is None:
                out.append(f"{esc}0;@{b}_ANSI@m\u2584")
            else:
                out.append(f"{esc}0;@{t}_ANSI@;@{b}_BG@m\u2580")
        lines.append("".join(out) + esc + "0m")
    word = "S A I N T O S"
    lines.append(" " * ((SIZE - len(word)) // 2) + f"{esc}1;@ACCENT_BRIGHT_ANSI@m{word}{esc}0m")
    return "\n".join(lines)


def write_template(path):
    s = open(path, encoding="utf-8").read()
    start, end = "        // >>> logo (tools/make-fetch-logo.py)\n", "        // <<< logo\n"
    i, j = s.index(start) + len(start), s.index(end)
    block = ('        "type": "data-raw",\n'
             f'        "width": {SIZE},\n'
             f'        "height": {SIZE // 2 + 1},\n'
             f'        "source": {json.dumps(logo_text())},\n')
    open(path, "w", encoding="utf-8", newline="\n").write(s[:i] + block + s[j:])


def preview(out):
    from PIL import Image, ImageDraw
    sg = {"ACCENT": (226, 170, 62), "ACCENT_BRIGHT": (244, 207, 122), "SECOND": (200, 40, 60),
          "SECOND_BRIGHT": (232, 72, 90), "C4": (74, 116, 216), "C12": (114, 152, 238), "C5": (154, 95, 208),
          "C2": (79, 174, 124)}
    px = 12
    im = Image.new("RGB", (SIZE * px + 40, SIZE * px + 70), (10, 11, 26))
    d = ImageDraw.Draw(im)
    for y, row in enumerate(grid()):
        for x, k in enumerate(row):
            if k:
                d.rectangle([20 + x * px, 20 + y * px, 20 + (x + 1) * px - 1, 20 + (y + 1) * px - 1], fill=sg[k])
    d.text((20 + SIZE * px // 2 - 45, SIZE * px + 35), "S A I N T O S", fill=sg["ACCENT_BRIGHT"])
    im.save(out)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--preview":
        preview(sys.argv[2])
    elif len(sys.argv) == 2:
        write_template(sys.argv[1])
    else:
        sys.exit(__doc__)
