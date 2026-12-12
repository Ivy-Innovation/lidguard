#!/usr/bin/env python3
"""The Windows icons for the tray app and its installer, from the repository's art/sprites.txt.

The same drawing as the macOS app icon: the guard mascot on a night tile with the thermal rule under it. Small sizes
(under 128 px) are the hinted layout of the Mac's 16 and 32 px icons, the small mascot on whole pixels; larger ones
draw the full mascot at a whole number of pixels per sprite pixel. Writes RGBA PNGs, one icon.ico holding every
size Windows asks for at 100 to 200% scaling, and the mascot as SVG for the panel (tray/ui/mascot.svg).

Run: python3 windows/art/icons.py   (from the repository root; no packages needed)
"""
import pathlib
import struct
import sys
import zlib

ROOT = pathlib.Path(__file__).resolve().parents[2]
SPRITES = ROOT / "art" / "sprites.txt"
OUT = ROOT / "windows" / "tray" / "icons"
UI = ROOT / "windows" / "tray" / "ui"

# The night palette (app/macos/Sources/LidguardKit/PixelSprite.swift): a near-black outline on the night ground.
COLOURS = {
    "k": 0x060816, "g": 0x52E3B4, "c": 0x52E3B4, "G": 0x1C9F7A, "w": 0xF4FFFA, "e": 0xFFFFFF,
    "a": 0xF5B748, "y": 0xFFE29A, "r": 0xFF6B57, "m": 0xB7BCD0, "d": 0x8C92AD,
}
TILE_TOP, TILE_BOTTOM = 0x1A2050, 0x0B0F22
THERMAL = [(0x3FC9B2, 0.0), (0x52E3B4, 0.52), (0xF5B748, 0.733), (0xFF6B57, 0.833), (0xE0443A, 1.0)]
ICO_SIZES = [16, 20, 24, 32, 40, 48, 64, 128, 256]
PNGS = {"32x32.png": 32, "128x128.png": 128, "128x128@2x.png": 256, "icon.png": 512}


def load_sprites(path):
    sprites, name = {}, None
    for line in path.read_text().split("\n"):
        if line.startswith("#"):
            continue
        if line.startswith("== "):
            name = line[3:].strip()
            sprites[name] = []
        elif line.strip() and name:
            sprites[name].append(line)
    return sprites


def rgb(c):
    return (c >> 16) & 255, (c >> 8) & 255, c & 255


def mix(a, b, t):
    return tuple(round(x + (y - x) * t) for x, y in zip(rgb(a), rgb(b)))


def thermal_at(t):
    for (c0, p0), (c1, p1) in zip(THERMAL, THERMAL[1:]):
        if t <= p1:
            return mix(c0, c1, 0 if p1 == p0 else (t - p0) / (p1 - p0))
    return rgb(THERMAL[-1][0])


class Canvas:
    def __init__(self, n):
        self.n = n
        self.px = [[(0, 0, 0, 0)] * n for _ in range(n)]

    def put(self, x, y, colour):
        if 0 <= x < self.n and 0 <= y < self.n:
            self.px[y][x] = (*colour, 255)

    def rect(self, x, y, w, h, colour):
        for yy in range(y, y + h):
            for xx in range(x, x + w):
                self.put(xx, yy, colour)

    def tile(self, inset, radius, gradient):
        n = self.n
        lo, hi = inset, n - inset
        for y in range(lo, hi):
            colour = mix(TILE_TOP, TILE_BOTTOM, (y - lo) / max(1, hi - lo - 1)) if gradient else rgb(TILE_BOTTOM)
            for x in range(lo, hi):
                cx = min(max(x + 0.5, lo + radius), hi - radius)
                cy = min(max(y + 0.5, lo + radius), hi - radius)
                if (x + 0.5 - cx) ** 2 + (y + 0.5 - cy) ** 2 <= radius ** 2:
                    self.put(x, y, colour)

    def sprite(self, rows, ox, oy, scale):
        for y, row in enumerate(rows):
            for x, ch in enumerate(row):
                if ch in COLOURS:
                    self.rect(ox + x * scale, oy + y * scale, scale, scale, rgb(COLOURS[ch]))

    def png(self):
        raw = b"".join(b"\x00" + b"".join(bytes(p) for p in row) for row in self.px)
        def chunk(kind, data):
            return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
        head = struct.pack(">IIBBBBB", self.n, self.n, 8, 6, 0, 0, 0)
        return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def draw(n, sprites):
    c = Canvas(n)
    if n < 128:
        # the Mac's hinted icon on a 16-unit grid, k pixels a unit, centred
        k = max(1, n // 16)
        o = (n - 16 * k) // 2
        c.tile(o + k, 3 * k, gradient=False)
        c.sprite(sprites["mascot-small"], o + 2 * k, o + 2 * k, k)
        for x, w, colour in [(2, 7, 0x52E3B4), (9, 3, 0xF5B748), (12, 2, 0xFF6B57)]:
            c.rect(o + x * k, o + 13 * k, w * k, k, rgb(colour))
        return c
    inset = round(n * 0.1)
    c.tile(inset, round(n * 0.18), gradient=True)
    rows = sprites["mascot"]
    m = max(1, n // 32)
    w, h = len(rows[0]) * m, len(rows) * m
    c.sprite(rows, (n - w) // 2, round(n * 0.70) - h, m)
    rule_w, rule_h = round(n * 0.46), max(1, round(n * 0.022))
    rx, ry = (n - rule_w) // 2, round(n * 0.765)
    for x in range(rule_w):
        c.rect(rx + x, ry, 1, rule_h, thermal_at(x / max(1, rule_w - 1)))
    return c


def ico(images):
    head = struct.pack("<HHH", 0, 1, len(images))
    offset = 6 + 16 * len(images)
    entries, blobs = b"", b""
    for n, data in images:
        entries += struct.pack("<BBBBHHII", n % 256, n % 256, 0, 0, 1, 32, len(data), offset)
        blobs += data
        offset += len(data)
    return head + entries + blobs


def svg(rows):
    """The sprite as inline-ready SVG: one rect per horizontal run of a colour, crisp edges."""
    rects = []
    for y, row in enumerate(rows):
        x = 0
        while x < len(row):
            ch = row[x]
            if ch not in COLOURS:
                x += 1
                continue
            start = x
            while x < len(row) and row[x] == ch:
                x += 1
            rects.append(f'<rect x="{start}" y="{y}" width="{x - start}" height="1" fill="#{COLOURS[ch]:06X}"/>')
    w, h = len(rows[0]), len(rows)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" '
            f'shape-rendering="crispEdges">{"".join(rects)}</svg>\n')


def main():
    sprites = load_sprites(SPRITES)
    for name in ("mascot", "mascot-small"):
        if name not in sprites:
            sys.exit(f"{SPRITES} has no sprite {name}")
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "icon.ico").write_bytes(ico([(n, draw(n, sprites).png()) for n in ICO_SIZES]))
    for name, n in PNGS.items():
        (OUT / name).write_bytes(draw(n, sprites).png())
    (UI / "mascot.svg").write_text(svg(sprites["mascot"]))
    print(f"wrote {OUT.relative_to(ROOT)}: icon.ico ({', '.join(map(str, ICO_SIZES))} px) and {', '.join(PNGS)}")


if __name__ == "__main__":
    main()
