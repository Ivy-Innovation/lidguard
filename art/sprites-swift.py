#!/usr/bin/env python3
"""Writes app/macos/Sources/LidguardKit/Sprites.swift from art/sprites.txt, so the app draws the same pixels as the
landing page. The app's tests read art/sprites.txt and fail if the Swift file has drifted from it.

Run: python3 art/sprites-swift.py   (from the repository root)
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / "art" / "sprites.txt"
TARGET = ROOT / "app" / "macos" / "Sources" / "LidguardKit" / "Sprites.swift"


def load():
    sprites, name = {}, None
    for line in SOURCE.read_text().split("\n"):
        if line.startswith("#"):
            continue
        if line.startswith("== "):
            name = line[3:].strip()
            sprites[name] = []
        elif line.strip() and name:
            sprites[name].append(line)
    for n, rows in sprites.items():
        if len({len(r) for r in rows}) != 1:
            raise SystemExit(f"{n}: rows of different widths")
    return sprites


def main():
    out = ["// Written by art/sprites-swift.py from art/sprites.txt. Do not edit; edit the source and run the script.",
           "",
           "/// The pixel grids the landing page and the app share, by name: one character per pixel, \".\" transparent.",
           "public enum Sprites {",
           "    public static let grids: [String: [String]] = ["]
    for name, rows in load().items():
        out.append(f'        "{name}": [')
        out.extend(f'            "{r}",' for r in rows)
        out.append("        ],")
    out += ["    ]", "}", ""]
    TARGET.write_text("\n".join(out))
    print(f"wrote {TARGET.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
