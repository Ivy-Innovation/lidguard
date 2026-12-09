#!/usr/bin/env python3
"""Draw the README's images from the landing page's pixel sprites (site/art/pixels.py).

Writes, next to this file:
  banner-dark.svg, banner-light.svg   the guard on a night tile above the thermal rule, for <picture>
  icon-*.svg                          section markers: a sprite on a small mint tile, readable on light and dark
  app-light.png, app-dark.png         the menu-bar app, from site/public/img, reduced to 256 colours

Run: python3 docs/readme/make.py   (from the repository root)
"""
import importlib.util
import pathlib
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
spec = importlib.util.spec_from_file_location("pixels", ROOT / "site" / "art" / "pixels.py")
px = importlib.util.module_from_spec(spec)
spec.loader.exec_module(px)

# The site's sprite colours (site/public/style.css, .p-X), as fills.
INK = "#12152A"
COLOURS = {"k": INK, "g": "#52E3B4", "c": "#52E3B4", "G": "#1C9F7A", "w": "#F4FFFA", "e": "#FFFFFF", "a": "#F5B748",
           "y": "#FFE29A", "r": "#FF6B57", "v": "#5E5B8C", "m": "#B7BCD0", "d": "#8C92AD", "q": INK}


def rects(rows, ox=0, oy=0, scale=1, colours=COLOURS):
    return "".join(f'<rect fill="{colours[c]}" x="{ox + x * scale}" y="{oy + y * scale}" width="{w * scale}" '
                   f'height="{scale}"/>' for c, x, y, w in px.runs(rows))


def write(name, text):
    (HERE / name).write_text(text)
    print(f"wrote docs/readme/{name} ({len(text)} bytes)")


# --- banner ------------------------------------------------------------------------------------------------------
W, H = 240, 72

THEMES = {
    "dark": {"tile": "#0E1330", "dusk": "#1B2250", "edge": "#2A3166", "star": "#FFF3C4", "moon": "#F2E6BE",
             "outline": "#060816", "label": "#9AA1C2", "warm": "#F5B748", "hot": "#FF6B57", "mark": "#F4FFFA"},
    "light": {"tile": "#E9EEF8", "dusk": "#D6DEF0", "edge": "#C4CDE3", "star": "#9AA3C4", "moon": "#C9B98A",
              "outline": INK, "label": "#4A4E63", "warm": "#9A5800", "hot": "#B8322A", "mark": INK},
}
STARS = [(14, 8), (31, 20), (52, 6), (70, 15), (88, 9), (150, 7), (166, 18), (183, 6), (204, 13), (226, 9), (196, 26),
         (40, 30), (224, 30), (20, 34)]
MOON = px.grid("""
...www...
.wwwww...
wwwww....
wwww.....
wwww.....
wwwww....
.wwwwww..
...www...
""")


def banner(theme):
    t = THEMES[theme]
    colours = dict(COLOURS, k=t["outline"])
    out = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W * 4}" height="{H * 4}" '
           f'shape-rendering="crispEdges" role="img" aria-label="lidguard: a pixel guard keeps watch over the '
           f'thermal rule, warm at 42 °C and off at 45 °C">',
           '<defs><linearGradient id="rule" x1="0" x2="1" y1="0" y2="0">'
           '<stop offset="0" stop-color="#3FC9B2"/><stop offset="0.52" stop-color="#52E3B4"/>'
           '<stop offset="0.733" stop-color="#F5B748"/><stop offset="0.833" stop-color="#FF6B57"/>'
           '<stop offset="1" stop-color="#E0443A"/></linearGradient>'
           f'<clipPath id="tile"><rect x="0" y="0" width="{W}" height="{H}" rx="6"/></clipPath></defs>',
           '<g clip-path="url(#tile)">',
           f'<rect fill="{t["tile"]}" x="0" y="0" width="{W}" height="{H}"/>']
    # A dithered band of dusk low down, as on the site's scene: sparse, then a checkerboard, then solid.
    out.append(f'<pattern id="d4" width="4" height="4" patternUnits="userSpaceOnUse">'
               f'<rect fill="{t["dusk"]}" x="0" y="0" width="1" height="1"/>'
               f'<rect fill="{t["dusk"]}" x="2" y="2" width="1" height="1"/></pattern>'
               f'<pattern id="d2" width="2" height="2" patternUnits="userSpaceOnUse">'
               f'<rect fill="{t["dusk"]}" x="0" y="0" width="1" height="1"/>'
               f'<rect fill="{t["dusk"]}" x="1" y="1" width="1" height="1"/></pattern>')
    out.append(f'<rect fill="url(#d4)" x="0" y="40" width="{W}" height="6"/>'
               f'<rect fill="url(#d2)" x="0" y="46" width="{W}" height="6"/>')
    out.append(f'<rect fill="{t["dusk"]}" x="0" y="52" width="{W}" height="{H - 52}"/>')
    for x, y in STARS:
        out.append(f'<rect fill="{t["star"]}" x="{x}" y="{y}" width="1" height="1"/>')
    for x, y in [(60, 26), (178, 30)]:
        out.append(f'<rect fill="{t["star"]}" x="{x}" y="{y - 1}" width="1" height="3"/>'
                   f'<rect fill="{t["star"]}" x="{x - 1}" y="{y}" width="3" height="1"/>')
    out.append(rects([r.replace("w", "u") for r in MOON], 24, 10, 1, dict(COLOURS, u=t["moon"])))
    # The guard, twice its sprite size, centred above the rule.
    gx, gy = (W - 32) // 2, 6
    out.append(rects(px.MASCOT, gx, gy, 2, colours))
    # Its dashed beam down to the rule.
    for y in range(gy + 32, 49, 3):
        out.append(f'<rect fill="#52E3B4" x="{W // 2 - 1}" y="{y}" width="2" height="1"/>')
    # The thermal rule: 20 to 50 °C, warm at 42, off at 45, a reading at 33 °C.
    rx, rw, ry = 40, 160, 52
    out.append(f'<rect fill="url(#rule)" x="{rx}" y="{ry}" width="{rw}" height="3"/>')

    def at(c):
        return rx + round((c - 20) / 30 * rw)
    out.append(f'<rect fill="{t["mark"]}" x="{at(33) - 1}" y="{ry - 2}" width="2" height="7"/>')
    for c, colour in ((42, t["warm"]), (45, t["hot"])):
        out.append(f'<rect fill="{colour}" x="{at(c)}" y="{ry + 3}" width="1" height="3"/>')
    font = 'font-family="ui-monospace, SFMono-Regular, Menlo, Consolas, monospace" font-size="5"'
    out.append(f'<text {font} fill="{t["warm"]}" x="{at(42) - 1}" y="{ry + 11}" text-anchor="end">42 °C warm</text>')
    out.append(f'<text {font} fill="{t["hot"]}" x="{at(45) + 2}" y="{ry + 11}">45 °C off</text>')
    out.append(f'<text {font} fill="{t["label"]}" x="{rx}" y="{ry + 11}">20 °C</text>')
    out.append('</g>')
    out.append(f'<rect fill="none" stroke="{t["edge"]}" stroke-width="0.5" x="0.25" y="0.25" width="{W - 0.5}" '
               f'height="{H - 0.5}" rx="6" shape-rendering="geometricPrecision"/>')
    out.append("</svg>\n")
    return "".join(out)


# --- section icons -----------------------------------------------------------------------------------------------
def icon(rows, scale):
    size = len(rows[0]) * scale
    pad = 2
    box = size + 2 * pad
    oy = pad + (size - len(rows) * scale) // 2
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {box} {box}" width="{box * 2}" height="{box * 2}" '
            f'shape-rendering="crispEdges" aria-hidden="true">'
            f'<rect fill="#E2F1EA" x="0" y="0" width="{box}" height="{box}" rx="3" shape-rendering="geometricPrecision"/>'
            + rects(rows, pad, oy, scale) + "</svg>\n")


ICONS = {
    "guard": (px.MASCOT, 1), "install": (px.ICON_INSTALL, 1), "on": (px.ICON_ON, 1), "close": (px.ICON_CLOSE, 1),
    "watch": (px.ICON_WATCH, 1), "warn": (px.WARN, 1), "cli": (px.CHIP_CLI, 2), "key": (px.CHIP_KEY, 2),
    "chart": (px.CHIP_CHART, 2), "fan": (px.CHIP_FAN, 2), "app": (px.CHIP_APP, 2), "down": (px.BTN_DOWN, 2),
    "heat": (px.RULE_HEAT, 1),
}


# --- screenshots -------------------------------------------------------------------------------------------------
def screenshots():
    from PIL import Image
    for theme in ("light", "dark"):
        src = ROOT / "site" / "public" / "img" / f"menu-03-on-timer-{theme}.webp"
        with tempfile.TemporaryDirectory() as tmp:
            png = pathlib.Path(tmp) / "shot.png"
            subprocess.run(["sips", "-s", "format", "png", str(src), "--out", str(png)], check=True,
                           capture_output=True)
            im = Image.open(png).convert("RGB")
            im = im.quantize(colors=256, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
            out = HERE / f"app-{theme}.png"
            im.save(out, optimize=True)
            print(f"wrote docs/readme/{out.name} ({out.stat().st_size} bytes)")


def main():
    for theme in THEMES:
        write(f"banner-{theme}.svg", banner(theme))
    for name, (rows, scale) in ICONS.items():
        write(f"icon-{name}.svg", icon(rows, scale))
    screenshots()


if __name__ == "__main__":
    main()
