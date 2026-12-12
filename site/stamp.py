#!/usr/bin/env python3
"""Gives every local asset reference in the site a content fingerprint (?v=<sha256 prefix>), so a changed image,
stylesheet, script or font always has a new URL. Assets are cached for a day (firebase.json); without this a returning
visitor keeps the old file under the same name. Run before every deploy; it is idempotent.

    python3 site/stamp.py          rewrites site/public/style.css and the pages (index.html, code-signing.html) in place
    python3 site/stamp.py --check  exits 1 if any reference is missing or stale
"""
import hashlib
import pathlib
import re
import sys

PUBLIC = pathlib.Path(__file__).resolve().parent / "public"
FILES = [PUBLIC / "style.css", PUBLIC / "index.html", PUBLIC / "code-signing.html"]  # style.css first: the pages fingerprint it
REF = re.compile(r'(?P<pre>(?:src|href|srcset)="|url\(")(?P<path>/[^"?#\s]+\.(?:webp|png|svg|css|js|woff2))(?:\?v=[0-9a-f]+)?(?P<post>")')


def digest(path: str) -> str:
    return hashlib.sha256((PUBLIC / path.lstrip("/")).read_bytes()).hexdigest()[:10]


def stamp(text: str) -> str:
    return REF.sub(lambda m: f'{m["pre"]}{m["path"]}?v={digest(m["path"])}{m["post"]}', text)


def main() -> int:
    check = "--check" in sys.argv
    stale = []
    for f in FILES:
        old = f.read_text()
        new = stamp(old)
        if new != old:
            stale.append(f.name)
            if not check:
                f.write_text(new)
    if check and stale:
        print("stale fingerprints in: " + ", ".join(stale))
        return 1
    print(("stamped " + ", ".join(stale)) if stale else "fingerprints current")
    return 0


if __name__ == "__main__":
    sys.exit(main())
