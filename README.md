<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/readme/banner-dark.svg">
  <img src="docs/readme/banner-light.svg" width="720" alt="lidguard: a pixel guard keeps watch over the thermal rule, warm at 42 °C and off at 45 °C">
</picture>

<h1>lidguard</h1>

<p><b>Keep a MacBook running with the lid closed, only when you ask,<br>with a root guard that switches it off when it gets risky.</b></p>

<p>
<a href="https://lidguard.ivy-innovation.com">Website</a> ·
<a href="https://github.com/Ivy-Innovation/lidguard/releases/latest/download/lidguard.dmg">Download for Mac</a> ·
<a href="https://github.com/Ivy-Innovation/lidguard/releases">Releases</a> ·
<a href="#-install">Install</a>
</p>

<p>
<a href="https://github.com/Ivy-Innovation/lidguard/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/Ivy-Innovation/lidguard?color=52E3B4&labelColor=12152A"></a>
<a href="LICENSE"><img alt="Licence: MIT" src="https://img.shields.io/badge/licence-MIT-52E3B4?labelColor=12152A"></a>
<img alt="macOS 14 or later for the app" src="https://img.shields.io/badge/macOS-14%2B-52E3B4?labelColor=12152A&logo=apple&logoColor=white">
<img alt="Apple silicon and Intel" src="https://img.shields.io/badge/universal-Apple%20silicon%20%2B%20Intel-52E3B4?labelColor=12152A">
<a href="https://github.com/Ivy-Innovation/lidguard/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/Ivy-Innovation/lidguard/actions/workflows/ci.yml/badge.svg?branch=main"></a>
</p>

</div>

## <img src="docs/readme/icon-watch.svg" width="22" height="22" alt=""> Why

`caffeinate` cannot keep a MacBook awake once the lid closes, unless it is on mains with an external display. lidguard can, on any power source, and only for as long as you ask. A small guard runs as root, checks the Mac every 30 seconds, and switches lid-closed running off on heat, a low battery, a lid warming up in a bag, a sensor it cannot read, or the end of your time.

<div align="center">
<table>
<tr>
<td align="center"><img src="docs/readme/app-light.png" width="300" alt="The lidguard menu in light mode, switched on until 16:40 with 1 h 42 min left: thermal pressure Nominal, battery 33.2 °C and charge 76%, all normal, the last hour of readings, the fans, and the switch-on commands."></td>
<td align="center"><img src="docs/readme/app-dark.png" width="300" alt="The same lidguard menu in dark mode."></td>
</tr>
<tr><td align="center" colspan="2"><sub>The menu-bar app, on with a timer. It shows what closing the lid would do right now, the guard's latest readings and the last hour.</sub></td></tr>
</table>
</div>

## <img src="docs/readme/icon-warn.svg" width="22" height="22" alt=""> Safety first

Read this before you use it.

- **Never put the Mac in a bag, a drawer, a sleeve or any closed space while lidguard is on.** A MacBook with the lid closed and sleep disabled keeps producing heat. In a bag it has almost no airflow, and the battery can reach temperatures that damage it or worse.
- **Heat is the risk.** The guard watches Apple's thermal pressure and the battery temperature and switches off when they go too high, but it reacts to readings every 30 seconds. It does not cool anything, it cannot see every component, and it cannot help if the Mac is somewhere it should not be.
- **You are responsible.** lidguard is provided as is, without warranty of any kind (see [LICENSE](LICENSE)). Use it on a hard, ventilated surface, preferably on mains power, and check on the Mac now and then. If you are not comfortable with that, use the Mac with the lid open.
- **Your session stays unlocked until the screen lock starts.** With sleep disabled, closing the lid does not lock the Mac by itself. lidguard turns the display off when the lid closes and, by default, refuses to switch on unless the screen locks immediately when the display turns off.

## <img src="docs/readme/icon-install.svg" width="22" height="22" alt=""> Install

lidguard needs macOS and an account with admin rights. Installing the guard asks for your password once; with `--passwordless` (see [Passwordless operation](#-passwordless-operation)) that is the last time.

### Homebrew

The command line tool and its guard. Homebrew 7 and later load a third-party tap only once you trust it, hence `brew trust`:

```sh
brew tap Ivy-Innovation/lidguard https://github.com/Ivy-Innovation/lidguard
brew trust ivy-innovation/lidguard
brew install lidguard
sudo lidguard install
```

To upgrade, run `sudo lidguard install` after `brew upgrade lidguard`: Homebrew updates the command, not the guard's root-owned copy. `lidguard status` and the menu-bar app say when the two releases differ, and the app's Update the guard does it with one password.

The menu-bar app, after the tap (it brings the formula with it, and its first run offers to install the guard):

```sh
brew install --cask lidguard-app
```

### Disk image

<a href="https://github.com/Ivy-Innovation/lidguard/releases/latest/download/lidguard.dmg"><img src="docs/readme/icon-down.svg" width="18" height="18" alt=""> <b>Download lidguard.dmg</b></a> (always the latest release), then drag `lidguard.app` to Applications. The app is signed with a Developer ID and notarised by Apple. It needs macOS 14 or later and the `lidguard` command, which it does not include: install the formula as above, and the app's first run then installs the guard.

<details>
<summary><b>What the install puts where, and what Homebrew does on upgrade</b></summary>

The repository is its own tap: the formula is `Formula/lidguard.rb` and the menu-bar app's cask is `Casks/lidguard-app.rb`. The formula installs the release tarball, whose fan helper is a universal binary signed with a Developer ID and notarised by Apple.

`sudo lidguard install` (or `sudo lidguard install --passwordless`) copies the guard to `/usr/local/libexec/lidguard-guard` and the fan helper to `/usr/local/libexec/lidguard-smc` (both root-owned) and loads two LaunchDaemons. The guard runs from that copy, never from the Homebrew prefix, because a root job must not run a file your user account could change.

`lidguard.app` puts lidguard in the menu bar: what closing the lid would do now, the guard's latest readings, the last hour of them, the fans, and switching on for 1 h, 2 h, 8 h or until you switch it off. It is a thin client of the `lidguard` command and decides nothing itself; if the app quits or is deleted, the guard keeps working as before. Its first run offers to install the guard. It needs macOS 14 or later, is signed with a Developer ID and notarised, and the release also has it as a zip and a disk image. `brew upgrade` and `brew uninstall --cask lidguard-app` quit the app and remove its login item, and leave the guard as it is: it belongs to the formula and `sudo lidguard install`. `brew uninstall --zap --cask lidguard-app` also runs `lidguard uninstall` (which switches lid-closed running off and removes the guard) and removes the app's preferences. See [app/README.md](app/README.md) for building it.

</details>

<details>
<summary><b>From a checkout</b></summary>

```sh
git clone https://github.com/Ivy-Innovation/lidguard.git
cd lidguard
make                         # builds the fan helper as you
sudo make install            # PREFIX=/usr/local by default
```

`make install` builds the fan helper if it is not built yet (`make` alone builds it, as your user, which is tidier: run `make` first), copies `lidguard` to `$PREFIX/bin`, the guard and the fan helper `lidguard-smc` to `$PREFIX/libexec`, the plist templates and an example config to `$PREFIX/share/lidguard`, then runs `lidguard install`. The helper is a small C program; building it needs the Xcode Command Line Tools (`xcode-select --install`). It needs root because it writes to `/usr/local`, `/Library/LaunchDaemons` and `/var/db`. `sudo make install PASSWORDLESS=1` runs `lidguard install --passwordless` instead, so the one password for `sudo` is the last one.

Check a fresh install end to end with `scripts/smoke-local.sh` (about four and a half minutes, lid open, on mains). It checks the jobs and files, switches lid-closed running on, waits for the loop's next pass (at most the interval plus 20 s), checks the cadence (at least three passes in 120 s, no gap over the interval plus 15 s), switches off, waits for a timer to run out, checks that a stray `disablesleep 1` is reset by the loop, and always leaves it off. With passwordless on it acts as root only through `sudo -n` guard subcommands, so it never asks for a password; otherwise it asks once.

</details>

## <img src="docs/readme/icon-on.svg" width="22" height="22" alt=""> Quick start

| Command | What it does |
| --- | --- |
| `lidguard on 2h` | Keep running with the lid closed for two hours, then back to normal by itself. |
| `lidguard on` | The same until `lidguard off` or the next restart. The guard still watches. |
| `lidguard off` | Back to normal: closing the lid sleeps the Mac. |
| `lidguard status` | What is on, and what the guard saw last. |
| `lidguard history` | The readings of the last 24 h, in words and sparklines. |

<details>
<summary><b>Every command, and when <code>on</code> refuses</b></summary>

| Command | What it does |
| --- | --- |
| `lidguard install` | Installs the guard and the reset job (asks for your password). |
| `lidguard install --passwordless` | The same, then `lidguard passwordless on`. |
| `lidguard on 2h` | Keeps the Mac running with the lid closed for two hours, then back to normal by itself. Durations: `90m`, `2h`, `1h30m`, from 1 minute up to `MAX_HOURS` (12 by default). |
| `lidguard on` | The same until `lidguard off` or the next restart. The guard still watches. |
| `lidguard off` | Back to normal: closing the lid sleeps the Mac. |
| `lidguard status` | The mode and end time, whether the guard is installed, the interval, passwordless, the fans, the history, and its last four log lines. With passwordless on it also shows whether the loop is running and the readings right now. This is the default with no command. |
| `lidguard status --json` | The same and more as a `lidguard-status/1` document: the mode, the guard's health, its latest readings with their age, the last switch-off and refusal, the thresholds, the fans, the history. Exit 0, or 2 when the guard is not installed. See [docs/contract.md](docs/contract.md). |
| `lidguard history` | The recorded readings of the last 24 h: passes, switch-offs and trips, the share of time at each thermal level, the range and mean of the battery temperature, the charge and each fan, a sparkline of each, and the events. `--since 7d` (`90m`, `24h`, up to `30d`) changes the range. |
| `lidguard history --json` | The same as a `lidguard-history/1` document; `--step 1m`, `5m`, `15m` or `1h` folds the passes into buckets. |
| `lidguard fan` | Each fan's speed, range, target and mode, whether lidguard holds them, and whether fan control is on. Reads only; no password. |
| `lidguard fan RPM` | Holds every fan at RPM (clamped to each fan's own range) for `FAN_HOLD_MINUTES`, then gives them back. Only with `FAN_CONTROL=1`. See [Fans](#-fans). |
| `lidguard fan auto` | Gives every fan back to the Mac's own control at once. |
| `lidguard config` | The settings the guard uses now, `KEY=value`, from `/etc/lidguard.conf` or the defaults. |
| `lidguard config KEY VALUE` | Sets one (for example `lidguard config FAN_CONTROL 1`) through the guard as root: writes `/etc/lidguard.conf` from the example's text when it is missing, changes only that key's line when it is there, and refuses an unknown key, a value outside its range, or a warm mark at or over the hot one. |
| `lidguard kick` | Runs one guard pass now and prints what it logged. For checks: the loop keeps its own rhythm either way. |
| `lidguard passwordless on` | Lets your account run the root guard through `sudo -n`, so no command above asks for a password again (asks for it this once). |
| `lidguard passwordless off` | Removes that; a password is asked again. |
| `lidguard uninstall` | Switches lid-closed running off and removes the guard and the reset job. |
| `lidguard version` | Prints the version. |

`on`, `off` and `kick` run the guard as root, since `pmset` needs root: through `sudo -n` with passwordless on, otherwise through `sudo`, which asks for your admin password. `on` refuses, and changes nothing, when the guard is not installed, when a reading is missing, when a switch-off rule's condition already holds (thermal pressure Heavy or worse, a battery at or over the warm mark, a low charge on battery), or when the screen lock is not immediate.

When the screen lock is not immediate and you run `on` in a terminal, lidguard offers to set it to immediate for you (`sysadminctl -screenLock immediate`, which asks for your password). Set `REQUIRE_IMMEDIATE_LOCK=0` to be warned instead of refused.

</details>

## <img src="docs/readme/icon-guard.svg" width="22" height="22" alt=""> How the guard decides

While lid-closed running is on, the guard reads thermal pressure, the battery's temperature and charge, the power source and the lid on every pass. It switches off on the first rule that trips, notifies you, and, if the lid is closed, puts the Mac to sleep. The values are the defaults; see [Configuration](#-configuration).

| | Rule | Switches off when (defaults) |
| --- | --- | --- |
| 1 | Critical heat | Thermal pressure reaches Trapping or Sleeping. At once. |
| 2 | Hot battery | The battery is at or over 45 °C. At once. |
| 3 | Low battery | On battery power at or under 15% charge. |
| 4 | Heavy load | Thermal pressure stays Heavy for 60 s (three passes in a row). |
| 5 | Warm battery | The battery stays at or over 42 °C for 90 s. |
| 6 | A warming lid | With the lid closed on battery, the battery warms 5 °C or more from its lowest reading in the last 10 minutes: the sign of a bag or a cushion. |
| 7 | Unread sensor | A reading the rules need cannot be taken for 60 s. The guard switches off rather than run blind. |
| 8 | Timer | The time you gave `lidguard on` has run out. |

Whatever happens, the guard puts sleep back at every boot, and a second, independent job turns it back on if the guard is ever removed. It also refuses to switch on unless the screen locks the moment the display turns off.

<details>
<summary><b>The loop, the readings and switching off, in full</b></summary>

launchd starts the guard (`lidguard-guard loop`) as root when it loads the job, so at every boot, and keeps it alive. The loop makes a pass, sleeps `INTERVAL_SECONDS` (30 by default), and repeats. A pass that fails is logged and the loop carries on; the fail-safe rules below live in the pass itself. SIGTERM (an unload, a shutdown) ends the loop at once and cleanly. If the loop ever exits, launchd starts it again within 10 seconds (`ThrottleInterval`).

The guard keeps its own time because launchd's `StartInterval` is not honoured to the second: macOS coalesces interval timers, and a live check of an earlier version, set to every 30 s, saw passes 42 s and then 151 s apart. A safety guard cannot be blind for minutes, and a timer must end on time. The guard runs as a Standard process, not a Background one, so its sleep does not get the timer slack macOS gives background work.

### When lid-closed running is off

The guard checks `pmset -g` and, if `SleepDisabled` reads anything but 0, sets `pmset -a disablesleep 0` and logs a `RESET` line. `pmset disablesleep` survives a restart, so this is what puts a Mac right after a crash, a restart, a power cut or a hand-typed `pmset`. Nothing else runs, and nothing is logged, while it is off.

### Whether it is on at all

The state file (`/var/db/lidguard/state`) is what says lid-closed running is on. It counts only when it is valid:

- a timed mode (`lidguard on 2h`) whose deadline has not passed. A timed mode survives a restart if its deadline is still ahead;
- an open-ended mode (`lidguard on`) recorded with the boot session it was set in (`sysctl kern.bootsessionuuid`). A restart starts a new session, so the mode ends at the first pass after it.

A missing, unreadable or corrupt state file (an unknown key, a value that is not a number, a link) counts as off and is removed. If sleep is enabled by hand (`sudo pmset -a disablesleep 0`) while lidguard is on, the guard ends its mode rather than fighting the change.

### When lid-closed running is on

Each pass reads:

| Reading | Source |
| --- | --- |
| Thermal pressure | `powermetrics --samplers thermal` (Nominal, Moderate, Heavy, Trapping, Sleeping). On Intel, `pmset -g therm` when powermetrics gives no level. |
| Battery temperature | `ioreg -r -n AppleSmartBattery`, `Temperature` (hundredths of a degree C). |
| Charge and power source | `pmset -g batt`. |
| Lid | `ioreg -r -k AppleClamshellState -d 4`. |
| Sleep setting | `pmset -g`, `SleepDisabled`. |

It logs one line with the readings, then switches off on the first rule that trips, in this order:

| Order | Rule | Trips when (defaults) |
| --- | --- | --- |
| 1 | `thermal-critical` | Thermal pressure is Trapping or Sleeping. At once. |
| 2 | `battery-hot` | The battery is at or over 45 C. At once. |
| 3 | `battery-low` | On battery power at or under 15% charge. |
| 4 | `thermal-heavy` | Thermal pressure has been Heavy for 60 s (three passes in a row). |
| 5 | `battery-warm` | The battery has been at or over 42 C for 90 s. |
| 6 | `lid-warming` | With the lid closed on battery, the battery has warmed 5 C or more from its lowest reading in the last 10 minutes. This is the sign of a bag or a cushion. |
| 7 | `unread` | A reading the rules need could not be taken for 60 s (three passes in a row). The fail-safe: the guard switches off rather than run blind. |
| 8 | `timer` | The time given to `lidguard on` has run out. |

Switching off sets `pmset -a disablesleep 0`, reads it back, removes the state, logs an `OFF (rule): detail` line and notifies the logged-in user. If the lid is closed it then puts the Mac to sleep at once (`pmset sleepnow`). If the read-back still shows sleep disabled, the guard logs an error, notifies, exits non-zero, and tries again on the next pass.

When the lid closes while lidguard is on, the guard turns the display off at once (`pmset displaysleepnow`), once per closure, so the screen lock starts.

The readings a Mac must give depend on the Mac: thermal pressure, the sleep setting and the power source on every Mac; on a laptop also the battery temperature, the lid, and the charge when on battery. A Mac counts as a laptop once it has shown a battery or a lid, and the guard remembers that, so a laptop whose battery stops answering trips the fail-safe instead of being taken for a desktop.

</details>

## <img src="docs/readme/icon-key.svg" width="22" height="22" alt=""> Passwordless operation

Without it, every `on`, `off` and `kick` asks for your admin password. `lidguard passwordless on` (or `lidguard install --passwordless`, or `sudo make install PASSWORDLESS=1`) asks for it one last time and writes `/etc/sudoers.d/lidguard`. That rule lets your account, and any program running as you, run the lidguard guard as root without a password, and nothing else.

<details>
<summary><b>The sudoers rule, and why the grant is narrow</b></summary>

The rule:

```
Defaults!/usr/local/libexec/lidguard-guard env_reset
you ALL = (root) NOPASSWD: /usr/local/libexec/lidguard-guard
```

**This lets your account, and any program running as you, run the lidguard guard as root without a password.** Nothing else: not `pmset`, not a shell, not any other command. Every root action `lidguard` and the smoke test need is one of the guard's own subcommands (`arm`, `disarm`, `kick`, `status`, `check-reset`, `passwordless`, `fan`, `uninstall`), and the CLI runs them as `sudo -n /usr/local/libexec/lidguard-guard SUBCOMMAND`. It falls back to a password prompt only when passwordless is off, or when `sudo -n` turns out to need a password after all.

Why that grant is narrow:

- **The guard is root-owned.** `passwordless on` refuses unless the guard file and every directory above it belong to root and are not writable by group or others, so no one without admin rights can change what the rule runs.
- **It takes only its own subcommands.** Each subcommand takes exactly the arguments it lists (`arm` a whole number of seconds or `indefinite`, `passwordless` `on` or `off`, `fan` `auto` or a whole number of at most five digits, the others none) and anything else is refused with exit 64 before it acts.
- **It ignores its test overrides as root.** The `LIDGUARD_*` variables that point the guard at fakes in the test suite are dropped whenever the guard runs as root, and the sudoers rule resets the environment besides, so a caller cannot point the root guard at another `pmset`, state directory or config.
- **What it can do is what `lidguard` does.** At worst, a program running as you could switch lid-closed running on (the guard's rules and refusals still apply, and the timer is capped by `MAX_HOURS`), switch it off, set `disablesleep 1` for one pass with `check-reset` (the loop undoes it), uninstall lidguard, or, only if you set `FAN_CONTROL=1`, hold the fans at a speed inside their own range for `FAN_HOLD_MINUTES` (never while the Mac is hot, and handed back on heat).
- **The fan helper is held to the guard's standard.** The guard runs `lidguard-smc` as root only when it is a regular, executable, root-owned file that no one else can write, in a root-owned directory chain closed to others; otherwise it never runs it, not even to read.

The file is written next to its target under a name `sudo` never reads, given mode 0440 and owner root:wheel, checked with `visudo -cf`, and only then renamed into place; a file `visudo` rejects is deleted, so an invalid sudoers file is never left behind. The rule names the user who ran `sudo` (else the user logged in at the console), never root. `lidguard passwordless off` removes the file, and `lidguard uninstall` removes it with everything else.

</details>

## <img src="docs/readme/icon-chart.svg" width="22" height="22" alt=""> Thermal history

Every pass of the guard, whether lid-closed running is on or off, appends one line of JSON to `/var/db/lidguard/history.jsonl`: the time, whether it was on, thermal pressure and where it came from, the battery temperature, the charge, the power source, the lid, the sleep setting and each fan's speed. Events go in the same file: switching on (with the timer), every switch-off with its reason and whether a safety rule tripped, refusals to switch on, a reset of a stray `disablesleep`, and every fan change.

<details>
<summary><b>Writing, rotation and what recording costs</b></summary>

```sh
lidguard history                         # the last 24 h in words and sparklines
lidguard history --since 7d              # a week
lidguard history --json --since 24h --step 5m   # for a chart: 5-minute buckets
```

`lidguard history` prints the number of passes and how many were on, switch-offs and trips, the share of passes at each thermal level, the lowest, highest and mean battery temperature, charge and fan speeds, one sparkline row for each (scaled to the time the passes cover, each column the worst of its passes), a row showing when it was on, and the events with their times. `--json` prints the `lidguard-history/1` document described in [docs/contract.md](docs/contract.md); with `--step`, each bucket keeps the worst thermal level, the highest temperature and fan speeds and the lowest charge, so a short spike never disappears into an average.

**Writing.** Each line is one write of well under a kilobyte to a file opened for appending, so a reader never meets half a line, and `lidguard history` skips (and counts) any line it cannot read, including a torn last line. The file is rotated when it holds a day, or when it reaches its share of `HISTORY_MAX_MB` (spread over `HISTORY_DAYS` plus one files): it becomes `history.1.jsonl`, and older files move up one number. Rotated files whose newest line is older than `HISTORY_DAYS` are deleted, and then the oldest go until the whole history fits in `HISTORY_MAX_MB`. A line is about 230 bytes, so a week at the default 30 s interval is about 4.5 MB, inside the default cap of 8 MB.

**The cost of recording while off.** While lid-closed running is on, the guard takes these readings anyway. While it is off, recording means reading them every pass too: `pmset -g`, `pmset -g batt`, two `ioreg` queries, the fan helper, and thermal pressure from the system's own pressure notification (`notifyutil -g com.apple.system.thermalpressurelevel`, the level macOS publishes for every process, 0 Nominal to 4 Sleeping) rather than `powermetrics`, which takes a one-second sample as root. Measured on an M1 Max, those reads take about 70 ms of wall time and 55 ms of CPU together; with the guard's own shell work a pass off costs, by estimate, around a tenth of a second of CPU every 30 s, well under 1% of one core. `HISTORY_POWERMETRICS_OFF=1` reads `powermetrics` while off as well (the same source as the switch-off rules, for about a second per pass), and `HISTORY=0` stops recording altogether: no readings are taken while off and nothing is written to the history.

Thermal pressure from the notification is the same scale as from `powermetrics` (both report Apple's pressure level; on an M1 Max both read Nominal at the same moment, and neither has yet been compared above it), but the switch-off rules keep `powermetrics` while on; `source` in the history and in `status --json` says which one a reading came from. The history lives in the state directory, so `lidguard uninstall` removes it.

</details>

## <img src="docs/readme/icon-fan.svg" width="22" height="22" alt=""> Fans

**Fan control is off by default, and you are responsible for what you set.** macOS controls the fans itself and has no public interface for anyone else to. lidguard reaches them the way every fan tool does, through the System Management Controller, with a small helper (`lidguard-smc`). A fan held at a low speed while the Mac works hard lets it run hotter than macOS would allow; a fan held high is loud and wears faster. lidguard limits both (below), but the choice to hold a fan is yours, and the warranty disclaimer in [LICENSE](LICENSE) applies to it as to everything else.

<details>
<summary><b>Holding the fans, getting them back, and which Macs</b></summary>

Reading is always on and needs no password: `lidguard fan` shows each fan's speed, its minimum and maximum, the target and whether it is automatic or manual; the history records each fan's speed every pass; `lidguard status --json` reports them.

To control them, turn fan control on with `lidguard config FAN_CONTROL 1` (or the Fan control switch in the app's Settings), then:

```sh
lidguard fan 3500   # hold every fan at 3500 rpm (each clamped to its own range) for 30 minutes
lidguard fan 3500   # again before then: the 30 minutes start over
lidguard fan auto   # give every fan back to the Mac now
```

**How to get back to automatic.** `lidguard fan auto` does it at once. Without it, the guard does it by itself:

- when the hold runs out (`FAN_HOLD_MINUTES`, 30 by default, 1 to 240), unless you asked again;
- whenever lid-closed running switches off, for any reason (`lidguard off`, a trip, the timer);
- on heat: thermal pressure Heavy or worse, or the battery at or over `BATTERY_WARM_C`. a hold is also refused while either is the case, so the Mac's own control stays in charge while it is hot;
- when the fans, the thermal pressure, or a laptop's battery temperature cannot be read;
- when `FAN_CONTROL` is set back to 0;
- when the guard's loop starts, so at every boot and after any restart of the job;
- on `lidguard uninstall`.

If the SMC does not take the release, the guard logs it, notifies once, and tries again every pass until it does; a restart of the Mac also hands the fans back. If the fans read automatic again by themselves (another tool, a wake), lidguard drops its hold without writing anything.

**lidguard never touches fans it does not hold.** A fan another tool holds at a manual speed (Macs Fan Control, for example) shows as `manual` with no lidguard hold, and lidguard writes nothing to it, ever. Do not let two tools hold the fans at once: they would overwrite each other.

**Which Macs.** The helper reads `FNum` (the count) and, per fan, `F<n>Ac`, `F<n>Mn`, `F<n>Mx`, `F<n>Tg` and the mode key `F<n>Md` (or `F<n>md`). Intel Macs store speeds as `fpe2`, Apple silicon as a 32-bit float; the helper handles both. A hold writes the mode key (manual) and the target; where the SMC has an `Ftst` key (earlier Apple silicon firmware) it sets that first, as the open-source fan tools do, and clears it once every fan is automatic again. Where the keys a write needs are missing, `lidguard fan` and `status --json` say "unsupported on this Mac" and a hold is refused. A MacBook Air has no fans and says so. lidguard's own tests write fans only through a fake; the write sequence has not yet been run by lidguard on real hardware, which is one more reason it is off by default. On an M1 Max (MacBookPro18,2, macOS 26.5) the helper reads two fans, 1499 to 5348 and 1499 to 5776 rpm, with `F0Md` and `F1Md` and no `Ftst`; another fan tool was holding them manual through `F<n>Md` at the time, which is the path lidguard's write takes there.

</details>

## <img src="docs/readme/icon-cli.svg" width="22" height="22" alt=""> Configuration

<details>
<summary><b>Every key in <code>/etc/lidguard.conf</code></b></summary>

The guard reads `/etc/lidguard.conf` on every pass, so a change applies within one interval. The file must be a regular file owned by root and not writable by group or others; otherwise it is ignored whole and the defaults run. Each line is `KEY=whole number`; blank lines and `#` comments are fine. The file is parsed, never sourced: anything that is not a known key with a whole number inside its range is ignored, the default stands, and the guard logs one line naming it (once, not every pass). `etc/lidguard.conf.example` (installed to `share/lidguard`) lists every key.

| Key | Default | Range | Meaning |
| --- | --- | --- | --- |
| `INTERVAL_SECONDS` | 30 | 10 to 60 | The time between the guard's passes. |
| `MAX_HOURS` | 12 | 1 to 24 | The longest `lidguard on DURATION`. |
| `THERMAL_HEAVY_SECONDS` | 60 | 0 to 300 | How long thermal pressure may stay Heavy. |
| `BATTERY_HOT_C` | 45 | 35 to 50 | Switch off at once at or over this battery temperature. |
| `BATTERY_WARM_C` | 42 | 30 to 47 | The warm mark. Must be below `BATTERY_HOT_C`, or both defaults are used. |
| `BATTERY_WARM_SECONDS` | 90 | 0 to 600 | How long the battery may stay at or over the warm mark. |
| `BATTERY_LOW_PCT` | 15 | 5 to 50 | Switch off on battery power at or under this charge. |
| `LID_RISE_C` | 5 | 1 to 15 | The warming, lid closed on battery, that counts as a bag. |
| `LID_RISE_SECONDS` | 600 | 60 to 3600 | The window for `LID_RISE_C`. |
| `UNREAD_SECONDS` | 60 | 30 to 300 | How long a required reading may stay unreadable. |
| `INTEL_SPEED_HEAVY_PCT` | 50 | 10 to 99 | Intel fallback: a CPU speed limit at or below this counts as Heavy. |
| `REQUIRE_IMMEDIATE_LOCK` | 1 | 0 or 1 | 1: `on` refuses unless the screen locks immediately. 0: warn only. |
| `NOTIFY` | 1 | 0 or 1 | 1: notify the logged-in user on a switch-off. 0: log only. |
| `HISTORY` | 1 | 0 or 1 | 1: record the readings every pass, on or off. 0: record nothing, and take no readings while off. |
| `HISTORY_DAYS` | 7 | 1 to 30 | How long rotated history files are kept. |
| `HISTORY_MAX_MB` | 8 | 1 to 64 | The most the whole history may take on disk. |
| `HISTORY_POWERMETRICS_OFF` | 0 | 0 or 1 | 1: read thermal pressure with `powermetrics` while off too, about a second per pass, instead of the system's notification. |
| `FAN_CONTROL` | 0 | 0 or 1 | 1: allow `lidguard fan RPM`. 0: lidguard never writes a fan (it still reads them). |
| `FAN_HOLD_MINUTES` | 30 | 1 to 240 | How long a `lidguard fan RPM` holds before the fans go back to automatic, unless asked again. |

Example:

```sh
lidguard config BATTERY_HOT_C 43   # one setting at a time, through the guard (no prompt with passwordless on)
lidguard config MAX_HOURS 8
lidguard config                    # what the guard will use
```

</details>

<details>
<summary><b>Files</b></summary>

| Path | What |
| --- | --- |
| `/usr/local/libexec/lidguard-guard` | The guard, root-owned. |
| `/usr/local/libexec/lidguard-smc` | The fan helper, root-owned; the guard runs it as root only while it stays that way. |
| `/Library/LaunchDaemons/io.ivy.lidguard.guard.plist` | Runs the guard's loop from load, kept alive. |
| `/Library/LaunchDaemons/io.ivy.lidguard.reset.plist` | The independent reset job (see Uninstall). |
| `/var/db/lidguard/` | The state, the closed-lid temperature samples, a laptop marker, the lock, the history (`history.jsonl` and its rotated files), the latest pass, the last switch-off and refusal, and a fan hold. |
| `/var/log/lidguard.log` | The log, rotated at 1 MB into `.1`, `.2` and `.3`. |
| `/etc/lidguard.conf` | Optional configuration. |
| `/etc/sudoers.d/lidguard` | Only with passwordless on: lets your account run the guard without a password. |

</details>

## <img src="docs/readme/icon-close.svg" width="22" height="22" alt=""> Uninstall

```sh
lidguard uninstall
```

<details>
<summary><b>What it removes, and uninstalling with Homebrew</b></summary>

This switches lid-closed running off, gives the fans back to automatic if lidguard held them, unloads both LaunchDaemons, and removes the guard, the fan helper, both plists, the state directory (with the history) and the sudoers file. The guard does all of it (`lidguard-guard uninstall`), so with passwordless on it asks for no password; otherwise it asks once. It leaves the log and `/etc/lidguard.conf` (if you made one); delete them by hand if you like. With a checkout, `sudo make uninstall` does the same and removes the files `make install` put under `PREFIX`.

**With Homebrew, run `lidguard uninstall` before `brew uninstall lidguard`.** A Homebrew formula has no uninstall hook, so `brew uninstall` cannot switch anything off or remove a LaunchDaemon. lidguard is built so that forgetting is still safe:

- The guard runs from its own root-owned copy in `/usr/local/libexec`, not from the Homebrew prefix, so removing the formula leaves the guard working: it still switches lid-closed running off on every rule and at the timer.
- `lidguard install` also loads a second, independent job, `io.ivy.lidguard.reset`. It uses only `/bin/sh` and `/usr/bin/pmset`, runs at every boot and every 5 minutes, and sets `pmset -a disablesleep 0` whenever the guard or its plist is gone. If the guard is deleted by hand, or a removal goes half way, the Mac can sleep again at the next boot at the latest. When the guard is in place the reset job does nothing. It keeps launchd's `StartInterval`: it is a backstop, so a run that comes a minute or two late (launchd coalesces interval timers) does no harm there, unlike in the guard.

To remove a leftover reset job by hand:

```sh
sudo launchctl bootout system/io.ivy.lidguard.reset
sudo rm /Library/LaunchDaemons/io.ivy.lidguard.reset.plist
```

</details>

## <img src="docs/readme/icon-heat.svg" width="22" height="22" alt=""> Limitations

- **Apple silicon and Intel read heat differently.** On Apple silicon, `powermetrics` reports Apple's thermal pressure level, the same scale macOS uses to throttle. `pmset -g therm` reports nothing useful there, so it is not used as a stand-in: if powermetrics fails, the reading is missing and the fail-safe applies. On Intel, recent macOS versions also report a pressure level through powermetrics; where they do not, the guard falls back to `pmset -g therm`: no recorded warning and a CPU speed limit of 100 is Nominal, a speed limit under 100 is Moderate, at or under `INTEL_SPEED_HEAVY_PCT` is Heavy, a thermal warning level of 1 to 4 is Heavy, and 5 or more is treated as Trapping. The Intel fallback was built from documented output formats and has not yet been checked on Intel hardware.
- **The battery temperature is the battery's, not the CPU's.** It rises slower than the processor, which is why thermal pressure is watched too.
- **Desktops** (Mac mini, iMac, Mac Studio, Mac Pro) have no battery or lid. The battery and lid rules are skipped and only the thermal rules, the fail-safe and the timer apply. `lidguard on` on a desktop simply keeps it from sleeping, which `caffeinate` may do more simply. A desktop on a UPS reads as on battery, but has no internal charge to watch.
- **Readings every 30 seconds** (`INTERVAL_SECONDS`). A fast change can run for up to one interval (plus any window) before the guard acts.
- **Notifications** go to the user logged in at the console. At the login window, or with no one logged in, the guard logs only.
- **The guard needs the system's tools**: `pmset`, `ioreg`, `powermetrics`, `notifyutil`, `sysctl`, `launchctl` and `osascript` at their usual paths.
- **Fans** are reached through the SMC, which Apple does not document; see [Fans](#-fans) for what has been checked and what has not.

## <img src="docs/readme/icon-app.svg" width="22" height="22" alt=""> How it differs from caffeinate and Amphetamine

`caffeinate` holds a power assertion that stops idle sleep while it runs. On a MacBook, closing the lid still sleeps the Mac unless it is in clamshell mode (mains power and an external display), because the lid close is not idle sleep. lidguard uses `pmset disablesleep 1`, which keeps the Mac running with the lid closed on any power source.

Amphetamine and similar menu-bar apps manage power assertions with a graphical interface, schedules and triggers. lidguard is a small command-line tool; its menu-bar app only drives that tool. What it adds is the root guard: it watches heat, charge, a warming closed lid and its own sensors, switches lid-closed running off when any of them goes wrong or its timer ends, and resets the setting at every boot.

Use `caffeinate` when the lid stays open or you have a clamshell set-up. Use lidguard when you want the lid closed and want something watching while it is.

## Development

<details>
<summary><b>Building and testing</b></summary>

```sh
brew install bats-core shellcheck check-jsonschema
make          # build the fan helper, libexec/lidguard-smc (universal; ARCHS= for this Mac only)
make test     # the bats suite, against fakes; no root, nothing on the real Mac changes
make lint     # shellcheck every script, plutil the plist templates, compile the helper with warnings as errors
```

The schema cases validate every document the CLI prints against `docs/schema` with `check-jsonschema` (or the older `jsonschema` command); without either they are skipped, and CI installs one. One case runs the real helper's `read` on the machine running the tests (read-only); no test writes a real fan.

The scripts are plain bash 3.2, the version macOS ships at `/bin/bash`. Every system command and path is overridable through an environment variable, which is how the suite runs entirely inside a temporary directory: `LIDGUARD_PMSET`, `LIDGUARD_IOREG`, `LIDGUARD_POWERMETRICS`, `LIDGUARD_OSASCRIPT`, `LIDGUARD_LAUNCHCTL`, `LIDGUARD_SUDO`, `LIDGUARD_SYSCTL`, `LIDGUARD_SYSADMINCTL`, `LIDGUARD_SLEEP`, `LIDGUARD_VISUDO`, `LIDGUARD_NOTIFYUTIL`, `LIDGUARD_SMC`, `LIDGUARD_SOURCE_SMC`, `LIDGUARD_SW_VERS`, `LIDGUARD_HISTORY_SEGMENT_BYTES`, `LIDGUARD_SUDOERS`, `LIDGUARD_CONSOLE`, `LIDGUARD_CONF`, `LIDGUARD_STATE_DIR`, `LIDGUARD_LOG`, `LIDGUARD_LOG_MAX_BYTES`, `LIDGUARD_GUARD`, `LIDGUARD_PLIST`, `LIDGUARD_RESET_PLIST`, `LIDGUARD_OWNER`, `LIDGUARD_GROUP`, `LIDGUARD_TRUST_UID` and `LIDGUARD_NOW`. `LIDGUARD_ALLOW_NONROOT` lets the guard run without root for tests, and `LIDGUARD_LOOP_MAX` ends the loop after that many passes. The guard drops every `LIDGUARD_*` variable when it runs as root, so none of these reach a real install, whoever starts it.

The fakes live in `test/fakes`, the fixtures in `test/fixtures` (see its README for which were captured from a real Mac). CI runs lint and the suite on `macos-latest`.

`history.bats` covers the history's lines, events, rotation, pruning and reader; `status_json.bats` the status document in each state; `fans.bats` every way a fan hold starts, is refused and ends, `lidguard fan`, and the real helper's argument checks. `guard_rules.bats` and `guard_safety.bats` hold the scenarios pass by pass, 30 seconds apart, the way the loop runs the guard. `guard_loop.bats` covers the loop itself (the interval, failed passes, SIGTERM), `kick`, `check-reset` and the argument checks; `passwordless.bats` the sudoers file and every CLI root action through `sudo -n`.

</details>

## Licence

MIT. See [LICENSE](LICENSE). To report a security problem, see [SECURITY.md](SECURITY.md).
