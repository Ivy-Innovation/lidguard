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
| `macos/Sources/LidguardKit` | Everything decided without a window, unit tested: the contract types, the fold from a status to the menu's view, the copy table, the safety bands, the glyphs and the app icon as vector drawings, the CLI's argv, the notification plan. |
| `macos/Sources/LidguardApp` | The SwiftUI app: the menu, Settings, first run, History, notifications, the Dock tile. |
| `macos/Tools/lidguard-assets` | Draws the app icon's sizes and the glyphs' SVG sources at build time. |
| `macos/Resources` | `Info.plist`, the asset catalogue's named colours, the glyphs' SVG sources. |
| `macos/Tests` | `swift test`: decoding against the contract's examples, every menu state, the copy table string for string, the timer's eighths, argv checks, contrast. |
| `docs/screenshots` | `live-*`: the running app's own windows. `rendered/`: every menu state, light and dark, from `--render-states`. |

## For checks

- `LIDGUARD_APP_FIXTURE=status.json` shows a status document from a file instead of running the CLI (a `history.json` beside it feeds History). Actions are off and preferences go to a separate domain, so a fixture run changes nothing.
- `LIDGUARD_APP_OPEN_MENU=1` opens the menu two seconds after launch; with `LIDGUARD_APP_SNAPSHOT=DIR` the app also draws its own open windows into PNGs, for a desk without a screen-recording grant.
- `lidguard.app/Contents/MacOS/lidguard --unregister-login-item` removes the login item and exits (the cask's uninstall step).
