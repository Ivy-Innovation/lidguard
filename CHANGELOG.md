# Changelog

All notable changes to lidguard are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [semantic versioning](https://semver.org/).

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
