#!/usr/bin/env python3
"""Hand-drawn pixel art for the lidguard landing page.

Each sprite is an ASCII grid: one character per pixel, '.' for transparent. The shared sprites (the mascot and the
icons) come from the repository's art/sprites.txt, which the menu-bar app draws from too; the hero scene is drawn
here. The script turns the grids into inline SVG (one <rect> per horizontal run of a colour, shape-rendering
crispEdges) and writes each SVG into public/index.html between its markers, <!-- px:NAME --> and <!-- /px:NAME -->.
Colours are CSS classes (p-X), so the stylesheet decides them for light and dark mode. The lid frames of the hero are
rasterised from the lid's angle.

Run: python3 art/pixels.py   (from the site directory)
"""
import math
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
INDEX = HERE.parent / "public" / "index.html"


def grid(text):
    rows = [r for r in text.strip("\n").split("\n")]
    width = len(rows[0])
    for i, r in enumerate(rows):
        if len(r) != width:
            sys.exit(f"row {i} is {len(r)} wide, not {width}: {r!r}")
    return rows

def load_sprites(path):
    """The shared sprites: '== name' then rows, '#' comments, blank lines between."""
    sprites, name = {}, None
    for line in path.read_text().split("\n"):
        if line.startswith("#"):
            continue
        if line.startswith("== "):
            name = line[3:].strip()
            sprites[name] = []
        elif line.strip() and name:
            sprites[name].append(line)
    for n, rows in sprites.items():
        grid("\n".join(rows))
    return sprites


# The sprites the site shares with the menu-bar app, from the repository's art/sprites.txt.
SPRITES = load_sprites(HERE.parent.parent / "art" / "sprites.txt")


def runs(rows, ox=0, oy=0):
    """Yield (char, x, y, w) for each horizontal run of one colour."""
    for y, row in enumerate(rows):
        x = 0
        while x < len(row):
            c = row[x]
            if c == ".":
                x += 1
                continue
            start = x
            while x < len(row) and row[x] == c:
                x += 1
            yield c, ox + start, oy + y, x - start


def rects(rows, ox=0, oy=0):
    return "".join(f'<rect class="p-{c}" x="{x}" y="{y}" width="{w}" height="1"/>' for c, x, y, w in runs(rows, ox, oy))


def pixels_to_rows(pix, w, h):
    rows = [["."] * w for _ in range(h)]
    for (x, y), c in pix.items():
        if 0 <= x < w and 0 <= y < h:
            rows[y][x] = c
    return ["".join(r) for r in rows]


def svg(name, w, h, body, cls, label=None):
    aria = f'role="img" aria-label="{label}"' if label else 'aria-hidden="true"'
    return (f'<svg class="{cls}" viewBox="0 0 {w} {h}" shape-rendering="crispEdges" {aria} '
            f'focusable="false">{body}</svg>')


# The mascot: the guard, a shield that stays awake. k outline, g body, G shade, w highlight, e eyes.
MASCOT = SPRITES["mascot"]

# The same guard with its eyes shut, for the blink.
MASCOT_BLINK = SPRITES["mascot-blink"]

# Step icons, 16 by 16.
ICON_INSTALL = SPRITES["icon-install"]

ICON_ON = SPRITES["icon-on"]

ICON_CLOSE = SPRITES["icon-close"]

ICON_WATCH = SPRITES["icon-watch"]

# Guard-rule icons, 12 by 12.
RULE_HEAT = SPRITES["rule-heat"]
RULE_HOTBATT = SPRITES["rule-hotbatt"]
RULE_LOWBATT = SPRITES["rule-lowbatt"]
RULE_LOAD = SPRITES["rule-load"]
RULE_WARMBATT = SPRITES["rule-warmbatt"]
RULE_BAG = SPRITES["rule-bag"]
RULE_SENSOR = SPRITES["rule-sensor"]
RULE_TIMER = SPRITES["rule-timer"]
WARN = SPRITES["warn"]

# Chip and button icons, 8 by 8. q is currentColor.
CHIP_CLI = SPRITES["chip-cli"]
CHIP_GUARD = SPRITES["chip-guard"]
CHIP_KEY = SPRITES["chip-key"]
CHIP_CHART = SPRITES["chip-chart"]
CHIP_FAN = SPRITES["chip-fan"]
CHIP_APP = SPRITES["chip-app"]
BTN_COPY = SPRITES["btn-copy"]
BTN_DOWN = SPRITES["btn-down"]


# The hero scene, 128 by 80 pixels.
W, H = 128, 80
HINGE = (90.0, 57.0)
LID_LEN = 54.0
DESK_Y = 63


def lid_frame(theta_deg):
    """Rasterise the lid at an angle from closed (0) to open (about 108 degrees)."""
    t = math.radians(theta_deg)
    d = (-math.cos(t), -math.sin(t))   # along the lid, away from the hinge
    n = (-math.sin(t), math.cos(t))    # towards the keyboard side
    pix = {}
    for y in range(H):
        for x in range(W):
            px, py = x + 0.5 - HINGE[0], y + 0.5 - HINGE[1]
            along = px * d[0] + py * d[1]
            across = px * n[0] + py * n[1]
            if -0.6 <= along <= LID_LEN and abs(across) <= 1.55:
                if theta_deg == 0:
                    pix[(x, y)] = "M" if across < -0.6 else "L"
                elif across > 0.5 and 2.5 < along < LID_LEN - 2:
                    pix[(x, y)] = "s"      # the lit screen face
                else:
                    pix[(x, y)] = "L"
    return pixels_to_rows(pix, W, H)


def scene():
    out = []
    # Sky with a dithered glow towards the desk: sparse, then a checkerboard, then solid.
    out.append('<defs>'
               '<pattern id="dith4" width="4" height="4" patternUnits="userSpaceOnUse">'
               '<rect class="p-dusk" x="0" y="0" width="1" height="1"/><rect class="p-dusk" x="2" y="2" width="1" height="1"/>'
               '</pattern>'
               '<pattern id="dith2" width="2" height="2" patternUnits="userSpaceOnUse">'
               '<rect class="p-dusk" x="0" y="0" width="1" height="1"/><rect class="p-dusk" x="1" y="1" width="1" height="1"/>'
               '</pattern></defs>')
    out.append(f'<rect class="p-sky" x="0" y="0" width="{W}" height="{DESK_Y}"/>')
    out.append(f'<rect fill="url(#dith4)" x="0" y="44" width="{W}" height="6"/>')
    out.append(f'<rect fill="url(#dith2)" x="0" y="50" width="{W}" height="6"/>')
    out.append(f'<rect class="p-dusk" x="0" y="56" width="{W}" height="{DESK_Y - 56}"/>')
    # Moon.
    moon = grid("""
...www...
.wwwww...
wwwww....
wwww.....
wwww.....
wwwww....
.wwwwww..
...www...
""")
    out.append('<g class="moon">' + rects([r.replace("w", "u") for r in moon], 14, 9) + "</g>")
    # Stars, in three twinkle groups.
    stars = [(30, 6, 1), (44, 14, 2), (61, 5, 3), (76, 11, 1), (97, 7, 2), (113, 15, 3), (120, 4, 1), (8, 26, 2),
             (24, 34, 3), (106, 28, 1), (118, 38, 2), (52, 25, 1), (88, 20, 3), (6, 44, 1), (36, 22, 2)]
    for g in (1, 2, 3):
        body = ""
        for x, y, grp in stars:
            if grp == g:
                body += f'<rect class="p-star" x="{x}" y="{y}" width="1" height="1"/>'
        out.append(f'<g class="tw tw{g}">{body}</g>')
    big = [(70, 30), (14, 52)]
    for x, y in big:
        out.append('<g class="tw tw2">'
                   f'<rect class="p-star" x="{x}" y="{y - 1}" width="1" height="3"/>'
                   f'<rect class="p-star" x="{x - 1}" y="{y}" width="3" height="1"/></g>')
    # Desk.
    out.append(f'<rect class="p-desk" x="0" y="{DESK_Y}" width="{W}" height="2"/>')
    out.append(f'<rect class="p-deskfront" x="0" y="{DESK_Y + 2}" width="{W}" height="{H - DESK_Y - 2}"/>')
    for gx, gy, gw in [(6, 69, 18), (40, 72, 26), (80, 68, 14), (100, 75, 22), (20, 77, 12), (62, 66, 9)]:
        out.append(f'<rect class="p-grain" x="{gx}" y="{gy}" width="{gw}" height="1"/>')
    # Shadow under the laptop.
    out.append(f'<rect class="p-shadow" x="35" y="{DESK_Y}" width="58" height="1"/>')
    # Thermometer standing on the desk, right of the laptop.
    tx, ty = 108, 37
    tube = grid("""
.kkk.
kwwwk
kw.wk
kw.wk
kw.wk
kw.wk
kw.wk
kw.wk
kw.wk
kw.wk
kwcwk
kwcwk
kwcwk
kwcwk
kwcwk
kwcwk
kwcwk
kwcwk
kwcwk
kwcwk
kwcwk
""")
    bulb = grid("""
.kkkkk.
kwcccwk
kcccccw
kcccccw
kwcccwk
.kkkkk.
""")
    bulb = [r[:6] + ("k" if r[6] == "w" else r[6]) for r in bulb]
    out.append(rects(tube, tx, ty))
    out.append(rects(bulb, tx - 1, ty + len(tube) - 1))
    # Limit tick at the top (45 C) and warm tick (42 C) beside the tube.
    out.append(f'<rect class="p-hot" x="{tx + 5}" y="{ty + 3}" width="3" height="1"/>')
    out.append(f'<rect class="p-warm" x="{tx + 5}" y="{ty + 6}" width="2" height="1"/>')
    out.append(f'<rect class="p-tick" x="{tx + 5}" y="{ty + 12}" width="2" height="1"/>')
    out.append(f'<rect class="p-tick" x="{tx + 5}" y="{ty + 17}" width="2" height="1"/>')
    # The mercury's top pixel comes and goes: a calm reading.
    out.append(f'<rect class="p-c merc" x="{tx + 2}" y="{ty + 9}" width="1" height="1"/>')
    # Laptop base.
    base = grid("""
.hhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhh.
LBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB
LBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB
.LLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLLL.
...KKKK..........................................KKKK...
""")
    out.append(rects(base, 36, 58))
    # The open-lid glow on the keyboard.
    out.append('<g class="glow">' + rects(["..ssss.ssssss.sssss.ssssssss.ssss.sssss.sss.ss.ss.sssss.."[:52]], 38, 58) + "</g>")
    # Lid frames: open, three on the way down, closed.
    for i, angle in enumerate([106, 74, 44, 18, 0]):
        out.append(f'<g class="lid lid{i}">' + rects(lid_frame(angle)) + "</g>")
    out.append('<g class="awake"><rect class="p-g" x="38" y="60" width="2" height="1"/></g>')
    # Terminal card above the open laptop is HTML, not pixels. The guard appears over the closed lid.
    gx, gy = 52, 30
    out.append('<g class="guard">'
               '<g class="ring ring1">'
               f'<rect class="p-g" x="{gx - 4}" y="{gy - 3}" width="3" height="1"/>'
               f'<rect class="p-g" x="{gx - 4}" y="{gy - 3}" width="1" height="3"/>'
               f'<rect class="p-g" x="{gx + 17}" y="{gy - 3}" width="3" height="1"/>'
               f'<rect class="p-g" x="{gx + 19}" y="{gy - 3}" width="1" height="3"/>'
               f'<rect class="p-g" x="{gx - 4}" y="{gy + 15}" width="1" height="3"/>'
               f'<rect class="p-g" x="{gx - 4}" y="{gy + 17}" width="3" height="1"/>'
               f'<rect class="p-g" x="{gx + 19}" y="{gy + 15}" width="1" height="3"/>'
               f'<rect class="p-g" x="{gx + 17}" y="{gy + 17}" width="3" height="1"/>'
               "</g>"
               '<g class="ring ring2">'
               f'<rect class="p-g" x="{gx - 7}" y="{gy - 6}" width="3" height="1"/>'
               f'<rect class="p-g" x="{gx - 7}" y="{gy - 6}" width="1" height="3"/>'
               f'<rect class="p-g" x="{gx + 20}" y="{gy - 6}" width="3" height="1"/>'
               f'<rect class="p-g" x="{gx + 22}" y="{gy - 6}" width="1" height="3"/>'
               f'<rect class="p-g" x="{gx - 7}" y="{gy + 18}" width="1" height="3"/>'
               f'<rect class="p-g" x="{gx - 7}" y="{gy + 20}" width="3" height="1"/>'
               f'<rect class="p-g" x="{gx + 22}" y="{gy + 18}" width="1" height="3"/>'
               f'<rect class="p-g" x="{gx + 20}" y="{gy + 20}" width="3" height="1"/>'
               "</g>"
               '<g class="eyes-open">' + rects(MASCOT, gx, gy) + "</g>"
               '<g class="eyes-shut">' + rects(MASCOT_BLINK, gx, gy) + "</g>"
               "</g>")
    # Dashed beam from the guard to the lid: it is watching.
    out.append('<g class="beam">' + "".join(
        f'<rect class="p-g" x="{gx + 7}" y="{y}" width="2" height="1"/>' for y in range(gy + 16, 56, 2)) + "</g>")
    # The fade between loops.
    out.append(f'<rect class="p-sky fader" x="0" y="0" width="{W}" height="{H}"/>')
    return svg("scene", W, H, "".join(out), "scene",
               "Pixel art: a laptop on a desk at night closes its lid, and a small shield with eyes appears over it and "
               "keeps watch while a thermometer beside it stays low.")


def mascot_svg(cls, label=None):
    return svg("mascot", 16, 15, rects(MASCOT), cls, label)


PIECES = {
    "scene": scene(),
    "brand": mascot_svg("px brand-mark"),
    "foot": mascot_svg("px foot-mark"),
    "icon-install": svg("i", 16, 16, rects(ICON_INSTALL), "px step-icon"),
    "icon-on": svg("i", 16, 16, rects(ICON_ON), "px step-icon"),
    "icon-close": svg("i", 16, 16, rects(ICON_CLOSE), "px step-icon"),
    "icon-watch": svg("i", 16, 16, rects(ICON_WATCH), "px step-icon"),
    "mascot-big": mascot_svg("px mascot-big"),
    "warn": svg("i", 12, 12, rects(WARN), "px warn-mark"),
    "rule-heat": svg("i", 12, 12, rects(RULE_HEAT), "px"),
    "rule-hotbatt": svg("i", 12, 12, rects(RULE_HOTBATT), "px"),
    "rule-lowbatt": svg("i", 12, 12, rects(RULE_LOWBATT), "px"),
    "rule-load": svg("i", 12, 12, rects(RULE_LOAD), "px"),
    "rule-warmbatt": svg("i", 12, 12, rects(RULE_WARMBATT), "px"),
    "rule-bag": svg("i", 12, 12, rects(RULE_BAG), "px"),
    "rule-sensor": svg("i", 12, 12, rects(RULE_SENSOR), "px"),
    "rule-timer": svg("i", 12, 12, rects(RULE_TIMER), "px"),
    "chip-cli": svg("i", 8, 8, rects(CHIP_CLI), "px chip-icon"),
    "chip-guard": svg("i", 8, 8, rects(CHIP_GUARD), "px chip-icon"),
    "chip-key": svg("i", 8, 8, rects(CHIP_KEY), "px chip-icon"),
    "chip-chart": svg("i", 8, 8, rects(CHIP_CHART), "px chip-icon"),
    "chip-fan": svg("i", 8, 8, rects(CHIP_FAN), "px chip-icon"),
    "chip-app": svg("i", 8, 8, rects(CHIP_APP), "px chip-icon"),
    "btn-copy": svg("i", 8, 8, rects(BTN_COPY), "px btn-icon"),
    "btn-down": svg("i", 8, 8, rects(BTN_DOWN), "px btn-icon"),
}


def main():
    html = INDEX.read_text()
    for name, piece in PIECES.items():
        pat = re.compile(rf"(<!-- px:{re.escape(name)} -->).*?(<!-- /px:{re.escape(name)} -->)", re.S)
        html, n = pat.subn(lambda m: m.group(1) + piece + m.group(2), html)
        if n == 0:
            print(f"note: no marker for {name}", file=sys.stderr)
    INDEX.write_text(html)
    print(f"wrote {INDEX} ({len(html)} bytes)")


if __name__ == "__main__":
    main()
