# lidguard for Windows (in development)

The Windows edition of lidguard: the same promise as on the Mac (keep a laptop running with the lid closed, only when you ask, with a guard that switches it back off when it gets risky), built for Windows 11 on x64 and Arm64. It is not ready to use. Nothing here installs anything yet.

## Help it along: run the probe

Windows laptops differ far more than Macs do. Some report their battery's temperature and some do not; some thermal zones are real and some are a fixed number the firmware never updates. The probe finds out what a laptop can tell lidguard, so the guard's rules are built on measurements rather than guesses.

It reads and changes nothing. No install, no setting touched; the only thing it does besides reading is 20 seconds of ordinary processor work, to see which thermal zones move.

1. Download `lidguard-probe.exe` for your laptop (x64, or arm64 for a Snapdragon laptop) from the latest `windows` workflow run's artefacts. It is not signed yet, so Windows may warn before running it.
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
| `crates/service` | The guard as a Windows service (a skeleton so far). |
| `crates/cli` | The `lidguard` command, with the macOS command's verbs (a skeleton so far). |
| `signing` | The SignPath artifact configuration (see the site's code signing policy). |
| `tray` | The tray app: Tauri 2, a WebView2 panel drawn with the site's stylesheet. |
| `probe` | The CI check of the probe's output. |
| `art/icons.py` | Draws the tray and installer icons from the repository's `art/sprites.txt`. |

## Building

Rust (the version in `rust-toolchain.toml`) on Windows 11. `cargo test --workspace` runs the tests; the core's tests run on any platform. The tray app's MSI needs the Tauri CLI: `npx @tauri-apps/cli@2 build --bundles msi` in `tray`. The workflow in `.github/workflows/windows.yml` builds and tests both architectures and keeps the unsigned builds as artefacts.
