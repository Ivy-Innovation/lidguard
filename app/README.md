# lidguard for the menu bar

`lidguard.app` puts lidguard in the macOS menu bar: what happens if you close the lid now, the readings the guard last took, the last hour of them, the fans, switch on for 1 h, 2 h, 8 h or until you switch it off, and switch off. It is a thin client of the `lidguard` command: it runs the CLI, reads `lidguard status --json` and `lidguard history --json` (see [docs/contract.md](../docs/contract.md)), and never decides anything about lid-closed running itself. If the app crashes, hangs or is deleted, the guard keeps working exactly as before.

**Never put the Mac in a bag or a closed space while lidguard is on.**

## Build

```sh
make app              # or app/build.sh: unit tests, then a universal release build, ad-hoc signed
app/build.sh --render # also draws every menu state into app/build/states
```

It needs Xcode 16 or later (Swift 6 toolchain) and builds for macOS 14 and later, arm64 and x86_64. The app lands at `app/build/lidguard.app`. The build signs ad hoc, so it runs on the Mac that built it; `scripts/release.sh` signs it with a Developer ID, notarises and staples it, and packages it for the `lidguard-app` cask.

## Layout

| Path | What |
| --- | --- |
| `macos/Sources/LidguardKit` | Everything decided without a window, unit tested: the contract types, the fold from a status to the menu's view (with the heat and battery warnings and cooling), the copy table, the safety bands, the pixel sprites (`Sprites.swift`, written from `art/sprites.txt`), the menu-bar glyphs and their animation, the app icon, the notifications' art, the CLI's argv, the notification plan, the palette and type names. |
| `macos/Sources/LidguardApp` | The SwiftUI app: the menu, Settings, first run, History, notifications, the Dock tile. |
| `macos/Tools/lidguard-assets` | Draws the app icon's sizes and every glyph frame's SVG source at build time. |
| `macos/Resources` | `Info.plist`, the asset catalogue's named colours (the safety bands, the accent, the night ground and the thermal scale), the glyphs' SVG sources, and `Fonts/` (IBM Plex Sans SemiBold and Plex Mono, SIL Open Font License, found through `ATSApplicationFontsPath`). |
| `macos/Tests` | `swift test`: decoding against the contract's examples, every menu state, the copy table string for string, the timer's eighths, the warnings and cooling from synthetic fixtures (`synthetic-*`, never captured from a Mac), argv checks, contrast, the palette against the site's stylesheet, the bundled faces, and every sprite, the small app icons and the notifications' art against goldens in `Goldens/`. |
| `docs/screenshots` | `rendered/`: every menu state, the glyphs and their frames, the icon and Dock tiles, first run, Settings, History and the notifications' art, light and dark, from `--render-states` (0.3.0). `live-*`: the running app's own windows, from 0.2 before the revamp. |

The look is the landing page's: night-blue grounds, the thermal scale and IBM Plex for headings and numerals, with pixel art as a second layer. The pixel grids live in one file, `art/sprites.txt`, read by the site's `site/art/pixels.py` and written into `Sprites.swift` by `python3 art/sprites-swift.py`; a test fails if the two drift apart. After a deliberate change to a sprite, run the script and `LIDGUARD_UPDATE_GOLDENS=1 swift test --package-path app/macos` to rewrite the goldens, then check the renders.

## For checks

- `LIDGUARD_APP_FIXTURE=status.json` shows a status document from a file instead of running the CLI (a `history.json` beside it feeds History). Actions are off and preferences go to a separate domain, so a fixture run changes nothing.
- `LIDGUARD_APP_OPEN_MENU=1` opens the menu two seconds after launch; with `LIDGUARD_APP_SNAPSHOT=DIR` the app also draws its own open windows into PNGs, for a desk without a screen-recording grant.
- With a fixture, `LIDGUARD_APP_OPEN_SETTINGS=general` (or `thresholds`, `guard`, `about`) opens Settings on that tab, and `LIDGUARD_APP_SNAPSHOT=DIR` draws it.
- `lidguard.app/Contents/MacOS/lidguard --unregister-login-item` removes the login item and exits (the cask's uninstall step).
