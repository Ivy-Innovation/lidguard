# lidguard for Windows (preview)

The Windows edition of lidguard: the same promise as on the Mac (keep a laptop running with the lid closed, only when you ask, with a guard that switches it back off when it gets risky), for Windows 11 on x64 and Arm64.

**This is a preview, and it is unsigned.** Windows will warn before running it. The guard, the command and the safety rules work and are tested end to end on GitHub's Windows machines, but those have no lid, battery or thermal zones, so nothing yet has been checked on a real laptop with its lid closed. Do not rely on it in a bag.

## Try the preview

From a release's `lidguard-windows-<version>-<x64|arm64>.zip`, unzip both programs into one folder and, in a terminal there:

```powershell
.\lidguard.exe install      # one UAC prompt: the service, the start-up reset task
.\lidguard.exe on 2h        # run with the lid closed for two hours (90m, 1h30m; up to MAX_HOURS)
.\lidguard.exe status       # the mode, the guard's latest readings, the last switch-off
.\lidguard.exe off          # back to your power plan's lid action
.\lidguard.exe uninstall    # switch off, put the lid action back, remove the service
```

`install` copies both programs to `C:\Program Files\lidguard`, makes `C:\ProgramData\lidguard` (administrators write, users read), and installs the service (LocalSystem, automatic, restarts on failure) and a task that puts the lid action back at start-up if lidguard left it changed. The service answers only the account that installed it and administrators, over a named pipe with a fixed list of requests.

| | Rule | Switches off when (defaults) |
| --- | --- | --- |
| 1 | Critical heat | A thermal zone comes within 5 C of its critical trip point. At once. |
| 2 | Hot battery | The battery is at or over 45 C. At once. Skipped where the battery reports no temperature. |
| 3 | Low battery | On battery at or under 15%. |
| 4 | Heavy load | A zone stays at or over its passive trip point, or the processor at or under half its speed, for 60 s. |
| 5 | Warm battery | The battery stays at or over 42 C for 90 s. |
| 6 | A warming lid | Lid closed on battery, warming 5 C from its lowest reading in 10 minutes (5 for a thermal zone): a bag. |
| 7 | Unread sensor | A reading the rules need is missing for 60 s, a thermal zone stuck on one value included. |
| 8 | Timer | The time you gave has run out. |

A switch-off with the lid closed hibernates (sleeps where hibernation is off). With no live thermal zone, `lidguard on` refuses; `lidguard config REQUIRE_HEAT_SENSOR 0` allows up to 2 hours on the battery rules and the timer. Stopping the service switches lid-closed running off. Not in this preview: adding the command to PATH, the tray app (a skeleton), toast notifications (a message box stands in), and the check that the account has a sign-in password or PIN.

## Help it along: run the probe

Windows laptops differ far more than Macs do. Some report their battery's temperature and some do not; some thermal zones are real and some are a fixed number the firmware never updates. The probe finds out what a laptop can tell lidguard, so the guard's rules are built on measurements rather than guesses.

It reads and changes nothing. No install, no setting touched; the only thing it does besides reading is 20 seconds of ordinary processor work, to see which thermal zones move.

1. Download `lidguard-probe-x64.exe` (or `-arm64.exe` for a Snapdragon laptop) from the latest Windows pre-release. It is not signed yet, so Windows may warn before running it.
2. Double-click it, or run it from a terminal. For the thermal zones' trip points, run it from a terminal opened with **Run as administrator**; without that everything else still works.
3. It prints a summary and writes `lidguard-probe-<time>.json` and `.txt` beside it. Attach the JSON to an issue.

The files hold the Windows version, the laptop's maker and model, and the readings. They do not hold the computer's name, your user name, or any serial number.

| Reads | From |
| --- | --- |
| Modern Standby or S3, hibernation, the lid switch | `GetPwrCapabilities`, `powercfg /a` |
| The lid-close action of every power plan, and any policy setting it | `PowerReadACValueIndex`, `PowerReadDCValueIndex` |
| The lid, the power source and the display | power setting notifications |
| Thermal zones, their trip points and whether they move under load | the Thermal Zone Information counter, `MSAcpi_ThermalZoneTemperature` (administrator) |
| The processor's performance limit | the Processor Information counter |
| Charge, and the battery's temperature where it reports one | `GetSystemPowerStatus`, `IOCTL_BATTERY_QUERY_INFORMATION`, the battery WMI classes |
| Fans, and whether a sleep study is available | `Win32_Fan`, `powercfg /sleepstudy` (only with `--sleep-study`, as administrator) |

`lidguard-probe --watch-minutes 30` then writes a line every 30 seconds for 30 minutes (`lidguard-watch-<time>.jsonl`): close the lid and leave it, and the log shows whether the laptop kept running and how warm it got. `lidguard-probe --help` lists the options.

## What is here

| Path | What |
| --- | --- |
| `crates/core` | The guard's rules and state machine, with no Windows calls in them, and their tests. |
| `crates/sys` | What lidguard reads from Windows, shared by the probe and the service. |
| `crates/probe` | The probe above. |
| `crates/service` | The guard as a Windows service. |
| `crates/cli` | The `lidguard` command, with the macOS command's verbs. |
| `signing` | The SignPath artifact configuration (see the site's code signing policy). |
| `tray` | The tray app: Tauri 2, a WebView2 panel drawn with the site's stylesheet. |
| `probe` | The CI check of the probe's output. |
| `scripts/e2e.ps1` | The end-to-end run on a throwaway machine (CI only: it installs the service). |
| `art/icons.py` | Draws the tray and installer icons from the repository's `art/sprites.txt`. |

## Building

Rust (the version in `rust-toolchain.toml`) on Windows 11. `cargo test --workspace` runs the tests; the core's tests run on any platform. The tray app's MSI needs the Tauri CLI: `npx @tauri-apps/cli@2 build --bundles msi` in `tray`. The workflow in `.github/workflows/windows.yml` builds and tests both architectures, runs the end-to-end cycle on the runner, and keeps the unsigned builds as artefacts.
