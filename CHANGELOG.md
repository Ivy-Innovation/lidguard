# Changelog

All notable changes to lidguard are recorded here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [semantic versioning](https://semver.org/).

## 0.1.0 (unreleased)

First public release.

### Added

- `lidguard` command: `install`, `on [DURATION]` (90m, 2h, 1h30m, or until `off` or the next restart), `off`, `status`, `uninstall`, `version`.
- `lidguard-guard`, a root LaunchDaemon run every 30 seconds and at boot, the only part of lidguard that changes `pmset disablesleep`.
- Switch-off rules: thermal pressure Trapping or Sleeping at once, Heavy for 60 s; battery at 45 C at once, at 42 C for 90 s; 15% charge on battery; a closed lid on battery warming 5 C within 10 minutes; any required reading unreadable for 60 s; the timer.
- Refusal to switch on when a rule's condition already holds, when a reading is missing, or when the screen lock is not immediate (configurable).
- Reset at boot and on every pass: sleep is enabled again unless a valid state asks otherwise (a live deadline, or an open-ended mode from the current boot session). A missing or corrupt state counts as off.
- Thermal readings from `powermetrics` on Apple silicon and Intel, with `pmset -g therm` as the fallback on Intel. Desktops without a battery skip the battery rules.
- `/etc/lidguard.conf`, parsed (never sourced), each value validated against its range.
- An independent reset job that enables sleep again if the guard or its plist is removed without `lidguard uninstall`.
- Size-based log rotation (1 MB, three old files), notifications passed to `osascript` as arguments.
- bats test suite against fakes, shellcheck, GitHub Actions CI on macOS, a Homebrew formula template and a live smoke test script.
