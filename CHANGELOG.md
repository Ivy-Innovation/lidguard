# Changelog

All notable changes to lidguard are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [semantic versioning](https://semver.org/).

## 0.3.1 (2026-12-10)

### Fixed

- `brew upgrade lidguard` updated the command but left the guard's root-owned copy on the old release, with nothing to say so. The CLI now warns on stderr, once per run (`status`, `on`, `off`, `kick`, `fan`, `config`), naming both releases and `sudo lidguard install`; the menu-bar app offers Update the guard, which reinstalls it with one admin password and keeps passwordless as it was; the formula's caveat, which Homebrew shows on every upgrade, says to reinstall the guard. Updating the guard always takes the password once: a guard that updated itself from files your account can write would let any program run as root.

## 0.3.0 (2026-12-10)

### Added

- `lidguard config` lists the settings the guard uses, and `lidguard config KEY VALUE` sets one through the guard's new `config-set` subcommand: it writes `/etc/lidguard.conf` from the example's text when the file is missing, changes only that key's line when it is there, and refuses an unknown key, a value outside its range, a warm mark at or over the hot one, or a config the guard would not trust. Passwordless covers it. Fan control no longer needs a hand-written file.
- The menu-bar app's Fan control switch in Settings, with the README's warning in one line; the menu's "fan control is off" note links to it.
- Three menu-bar states: a flame badge while thermal pressure is Moderate or Heavy before its rule trips, a battery badge while the battery's temperature or its charge on battery is in the warm band, and cooling after a switch-off for heat until the reading is back under its warm mark. The menu says what the guard will do about each.
- A setting for how the menu-bar icon moves: Warnings only (the default), Always or Never. Nothing moves with Reduce Motion on or while the display sleeps.
- A pixel picture on each notification for the kind of switch-off.

### Changed

- The app takes the landing page's look: the guard mascot as the app icon and Dock tile, pixel glyphs in the menu bar, the guard on a night tile in the menu, pixel icons for the readings, Settings' tabs and first run, IBM Plex for headings and numerals, the thermal scale under the battery's reading and behind History's battery chart, and the safety bands' colours from the same scale (each still with its word and shape).
- The site and the app draw their pixel art from one file, `art/sprites.txt`.
- The Thresholds tab applies its changes through `lidguard config KEY VALUE`, one key per call.

### Fixed

- Settings opened from outside the menu (a notification, a link) did nothing on macOS 14 and later; it now opens through the app menu's own Settings item.

## 0.2.2 (2026-12-09)

### Added

- Each release also carries the disk image as `lidguard.dmg`, so `releases/latest/download/lidguard.dmg` always fetches the newest app. The site's Download for Mac button links to it.

### Fixed

- Install instructions and the app's copied command include `brew trust ivy-innovation/lidguard`: Homebrew 7 and later refuse to load a formula or cask from a tap nobody has trusted.
- `lidguard install` over a running guard tries the LaunchDaemon's bootstrap up to three times, 2 s apart: right after the old job is unloaded, launchd can refuse with "Bootstrap failed: 5", which left the guard unloaded until the next install.
- The first-run window copied `brew install Ivy-Innovation/lidguard/lidguard`, which cannot find this tap; it now copies the command that taps the repository by URL and installs the formula.

## 0.2.1 (2026-12-09)

The first public release. It replaces 0.2.0, which was withdrawn before the repository was published.

### Changed

- The `lidguard-app` cask no longer runs `lidguard uninstall` in its `uninstall` stanza, which Homebrew also runs on `brew upgrade`: upgrading or uninstalling the app now leaves the guard installed. `brew uninstall --zap --cask lidguard-app` removes the guard. A test checks that only `zap` calls `lidguard uninstall`.

### Added

- `CONTRIBUTING.md`, and a link to the release's disk image in the README.

### Fixed

- The app named a placeholder organisation: its "lidguard command not found" state now copies the command that taps `Ivy-Innovation/lidguard` and installs the formula, and Settings links to the repository. The schemas' `$id` name the repository too.
- `app/build.sh` strips the app binary's debug map, which held the build machine's absolute paths.

## 0.2.0 (2026-12-08)

Thermal history, a JSON contract for programs that drive lidguard, opt-in fan control, and a menu-bar app.

### Added

- `lidguard status --json`: a `lidguard-status/1` document (the mode and timer, the guard's health and heartbeat, its latest readings with units and their age, the last switch-off and whether it was a trip, the last refusal, the screen lock, every threshold with its default and range, the fans, the history, passwordless). Exit 0, or 2 with the document when the guard is not installed.
- `docs/contract.md` and closed JSON Schemas in `docs/schema/` for `lidguard-status/1` and `lidguard-history/1`, with examples in `docs/examples/`. The test suite validates every document the CLI prints against them.
- The thermal history: every pass, on or off, the guard appends one JSON line (thermal pressure and its source, battery temperature, charge, power source, lid, the sleep setting, each fan's speed) to `/var/db/lidguard/history.jsonl`, with events for on, off (reason and trip), refusals, resets and fan changes. Rotated daily and at its share of `HISTORY_MAX_MB`; rotated files go after `HISTORY_DAYS` or when the total is over the cap. Each line is one small appending write, and the reader skips and counts anything it cannot read.
- `lidguard history [--since D] [--json] [--step S]`: a summary with sparklines and events, or `lidguard-history/1`, in buckets folded towards safety (worst level, highest temperature and fan speed, lowest charge).
- While off, thermal pressure for the history comes from the system's pressure notification (`notifyutil`), not `powermetrics`: a pass off costs a few short processes. `HISTORY_POWERMETRICS_OFF=1` uses `powermetrics` instead; `HISTORY=0` records nothing and takes no readings while off.
- `lidguard-smc`, a small C helper built by `make` (universal, arm64 and x86_64): `read` (each fan's actual, minimum, maximum and target speed and mode, as any user), `probe` (the SMC's F keys, read-only), `set FAN auto|RPM` (root only, clamped).
- `lidguard fan` (read), `lidguard fan RPM` and `lidguard fan auto`, through the new guard subcommand `fan auto|RPM`. Off unless `FAN_CONTROL=1`. A hold sets every fan, clamped to its own range, for `FAN_HOLD_MINUTES` (30) unless renewed, and is refused while the Mac is hot. The guard gives every fan back to automatic when the hold ends, at any switch-off, on heat, when fans, thermal pressure or the battery temperature cannot be read, when `FAN_CONTROL` goes back to 0, at the start of its loop (every boot) and on uninstall; a release the SMC does not take stays owed until it does. It never writes a fan it does not hold.
- The guard subcommand `config-spec` (each key's value, default and range, and the config notes), read by `status --json`.
- Config keys `HISTORY`, `HISTORY_DAYS`, `HISTORY_MAX_MB`, `HISTORY_POWERMETRICS_OFF`, `FAN_CONTROL`, `FAN_HOLD_MINUTES`.
- `lidguard.app`, a menu-bar app for macOS 14 and later (universal, signed with a Developer ID and notarised): what closing the lid would do now, the guard's latest readings and their age, the last hour of history, the fans, switching on for 1 h, 2 h, 8 h or until off, and switching off. It runs the CLI and reads `status --json` and `history --json`, and decides nothing itself. `make app` builds it; its unit tests decode documents the 0.2.0 CLI itself printed, as well as the contract's examples.
- Homebrew: the repository is its own tap, with the `lidguard` formula and the `lidguard-app` cask. The release tarball carries the fan helper prebuilt, signed and notarised; `scripts/release.sh` builds, signs, notarises and packages a release.
- The smoke test checks, read-only, that the history grew and holds the run's events, that `status --json` reports a healthy guard, that `history --json` has the run's samples, and that the fan helper is root-owned and reads the SMC.

### Changed

- `lidguard install` and `make install` put the fan helper beside the guard, root-owned; `lidguard uninstall` gives the fans back and removes it with the history.
- The guard runs the helper as root only when it is a regular, executable, root-owned file no one else can write, in a root-owned directory chain; otherwise not at all.
- Fan reading and the history run outside errexit: nothing in them can fail a pass or keep a switch-off rule from running.
- `lidguard status` shows the fans and the history.

## 0.1.0 (unreleased)

First public release.

### Added

- `lidguard` command: `install [--passwordless]`, `on [DURATION]` (90m, 2h, 1h30m, or until `off` or the next restart), `off`, `status`, `kick`, `passwordless on|off`, `uninstall`, `version`.
- `lidguard-guard`, the only part of lidguard that changes `pmset disablesleep`. A root LaunchDaemon runs it as one long-running loop from boot (`KeepAlive`, `RunAtLoad`, `ThrottleInterval` 10, no `StartInterval`): a pass, a sleep of `INTERVAL_SECONDS` (30 by default, 10 to 60), again. launchd's `StartInterval` was tried first and passes came up to 151 s apart, because macOS coalesces interval timers. A failed pass is logged and the loop carries on; SIGTERM ends it at once.
- Guard subcommands for every root action: `arm`, `disarm`, `kick` (one pass now), `status` (the loop, the reset job, the interval, the readings), `check-reset` (for the smoke test), `passwordless on|off` and `uninstall`. Each takes exactly the arguments it lists; anything else is refused. Running as root, the guard drops every `LIDGUARD_*` override.
- Opt-in passwordless operation: `/etc/sudoers.d/lidguard` (mode 0440, root:wheel, checked with `visudo -cf` before it is moved into place) lets the installing user run the root-owned guard, and nothing else, with `sudo -n`. Refused unless the guard and every directory above it are root-owned and closed to group and other writes. Removed by `passwordless off` and by `uninstall`.
- Switch-off rules: thermal pressure Trapping or Sleeping at once, Heavy for 60 s; battery at 45 C at once, at 42 C for 90 s; 15% charge on battery; a closed lid on battery warming 5 C within 10 minutes; any required reading unreadable for 60 s; the timer.
- Refusal to switch on when a rule's condition already holds, when a reading is missing, or when the screen lock is not immediate (configurable).
- Reset at boot and on every pass: sleep is enabled again unless a valid state asks otherwise (a live deadline, or an open-ended mode from the current boot session). A missing or corrupt state counts as off.
- Thermal readings from `powermetrics` on Apple silicon and Intel, with `pmset -g therm` as the fallback on Intel. Desktops without a battery skip the battery rules.
- `/etc/lidguard.conf`, parsed (never sourced), each value validated against its range.
- An independent reset job that enables sleep again if the guard or its plist is removed without `lidguard uninstall`.
- Size-based log rotation (1 MB, three old files), notifications passed to `osascript` as arguments.
- bats test suite against fakes, shellcheck, GitHub Actions CI on macOS, a Homebrew formula template and a live smoke test script that waits for the loop's passes, checks their cadence (at least three in 120 s), and needs no password with passwordless on.
