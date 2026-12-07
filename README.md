# lidguard

Keep a MacBook running with the lid closed, only when you ask for it, with a root guard that switches it back off when it gets risky.

```sh
lidguard on 2h      # keep running with the lid closed for two hours
lidguard off        # back to normal: closing the lid sleeps the Mac
lidguard status     # what is on, and what the guard saw last
```

While lid-closed running is on, a small root guard makes a pass every 30 seconds. It reads thermal pressure, the battery's temperature and charge, the power source and the lid, and switches lid-closed running off (with a notification) on heat, a low battery, a closed lid that keeps warming on battery (a bag), sensors it cannot read, or the end of the timer. It also resets the setting at every boot, so a crash or a restart never leaves the Mac unable to sleep.

## Safety first

Read this before you use it.

- **Never put the Mac in a bag, a drawer, a sleeve or any closed space while lidguard is on.** A MacBook with the lid closed and sleep disabled keeps producing heat. In a bag it has almost no airflow, and the battery can reach temperatures that damage it or worse.
- **Heat is the risk.** The guard watches Apple's thermal pressure and the battery temperature and switches off when they go too high, but it reacts to readings every 30 seconds. It does not cool anything, it cannot see every component, and it cannot help if the Mac is somewhere it should not be.
- **You are responsible.** lidguard is provided as is, without warranty of any kind (see [LICENSE](LICENSE)). Use it on a hard, ventilated surface, preferably on mains power, and check on the Mac now and then. If you are not comfortable with that, use the Mac with the lid open.
- **Your session stays unlocked until the screen lock starts.** With sleep disabled, closing the lid does not lock the Mac by itself. lidguard turns the display off when the lid closes and, by default, refuses to switch on unless the screen locks immediately when the display turns off.

## Install

lidguard needs macOS and an account with admin rights. Installing the guard asks for your password once. With `--passwordless` (see [Passwordless operation](#passwordless-operation)) that is the last time: `on`, `off`, `kick`, `uninstall` and the smoke test never ask again.

### Homebrew

```sh
brew tap ORG/lidguard https://github.com/ORG/lidguard
brew install lidguard
sudo lidguard install
```

`sudo lidguard install` (or `sudo lidguard install --passwordless`) copies the guard to `/usr/local/libexec/lidguard-guard` (root-owned) and loads two LaunchDaemons. The guard runs from that copy, never from the Homebrew prefix, because a root job must not run a file your user account could change.

### From a checkout

```sh
git clone https://github.com/ORG/lidguard.git
cd lidguard
sudo make install            # PREFIX=/usr/local by default
```

`make install` copies `lidguard` to `$PREFIX/bin`, the guard to `$PREFIX/libexec`, the plist templates and an example config to `$PREFIX/share/lidguard`, then runs `lidguard install`. It needs root because it writes to `/usr/local`, `/Library/LaunchDaemons` and `/var/db`. `sudo make install PASSWORDLESS=1` runs `lidguard install --passwordless` instead, so the one password for `sudo` is the last one.

Check a fresh install end to end with `scripts/smoke-local.sh` (about four and a half minutes, lid open, on mains). It checks the jobs and files, switches lid-closed running on, waits for the loop's next pass (at most the interval plus 20 s), checks the cadence (at least three passes in 120 s, no gap over the interval plus 15 s), switches off, waits for a timer to run out, checks that a stray `disablesleep 1` is reset by the loop, and always leaves it off. With passwordless on it acts as root only through `sudo -n` guard subcommands, so it never asks for a password; otherwise it asks once.

## Usage

| Command | What it does |
| --- | --- |
| `lidguard install` | Installs the guard and the reset job (asks for your password). |
| `lidguard install --passwordless` | The same, then `lidguard passwordless on`. |
| `lidguard on 2h` | Keeps the Mac running with the lid closed for two hours, then back to normal by itself. Durations: `90m`, `2h`, `1h30m`, from 1 minute up to `MAX_HOURS` (12 by default). |
| `lidguard on` | The same until `lidguard off` or the next restart. The guard still watches. |
| `lidguard off` | Back to normal: closing the lid sleeps the Mac. |
| `lidguard status` | The mode and end time, whether the guard is installed, the interval, passwordless, and its last four log lines. With passwordless on it also shows whether the loop is running and the readings right now. This is the default with no command. |
| `lidguard kick` | Runs one guard pass now and prints what it logged. For checks: the loop keeps its own rhythm either way. |
| `lidguard passwordless on` | Lets your account run the root guard through `sudo -n`, so no command above asks for a password again (asks for it this once). |
| `lidguard passwordless off` | Removes that; a password is asked again. |
| `lidguard uninstall` | Switches lid-closed running off and removes the guard and the reset job. |
| `lidguard version` | Prints the version. |

`on`, `off` and `kick` run the guard as root, since `pmset` needs root: through `sudo -n` with passwordless on, otherwise through `sudo`, which asks for your admin password. `on` refuses, and changes nothing, when the guard is not installed, when a reading is missing, when a switch-off rule's condition already holds (thermal pressure Heavy or worse, a battery at or over the warm mark, a low charge on battery), or when the screen lock is not immediate.

When the screen lock is not immediate and you run `on` in a terminal, lidguard offers to set it to immediate for you (`sysadminctl -screenLock immediate`, which asks for your password). Set `REQUIRE_IMMEDIATE_LOCK=0` to be warned instead of refused.

## Passwordless operation

Without it, every `on`, `off` and `kick` asks for your admin password. `lidguard passwordless on` (or `lidguard install --passwordless`, or `sudo make install PASSWORDLESS=1`) asks for it one last time and writes `/etc/sudoers.d/lidguard`:

```
Defaults!/usr/local/libexec/lidguard-guard env_reset
you ALL = (root) NOPASSWD: /usr/local/libexec/lidguard-guard
```

**This lets your account, and any program running as you, run the lidguard guard as root without a password.** Nothing else: not `pmset`, not a shell, not any other command. Every root action `lidguard` and the smoke test need is one of the guard's own subcommands (`arm`, `disarm`, `kick`, `status`, `check-reset`, `passwordless`, `uninstall`), and the CLI runs them as `sudo -n /usr/local/libexec/lidguard-guard SUBCOMMAND`. It falls back to a password prompt only when passwordless is off, or when `sudo -n` turns out to need a password after all.

Why that grant is narrow:

- **The guard is root-owned.** `passwordless on` refuses unless the guard file and every directory above it belong to root and are not writable by group or others, so no one without admin rights can change what the rule runs.
- **It takes only its own subcommands.** Each subcommand takes exactly the arguments it lists (`arm` a whole number of seconds or `indefinite`, `passwordless` `on` or `off`, the others none) and anything else is refused with exit 64 before it acts.
- **It ignores its test overrides as root.** The `LIDGUARD_*` variables that point the guard at fakes in the test suite are dropped whenever the guard runs as root, and the sudoers rule resets the environment besides, so a caller cannot point the root guard at another `pmset`, state directory or config.
- **What it can do is what `lidguard` does.** At worst, a program running as you could switch lid-closed running on (the guard's rules and refusals still apply, and the timer is capped by `MAX_HOURS`), switch it off, set `disablesleep 1` for one pass with `check-reset` (the loop undoes it), or uninstall lidguard.

The file is written next to its target under a name `sudo` never reads, given mode 0440 and owner root:wheel, checked with `visudo -cf`, and only then renamed into place; a file `visudo` rejects is deleted, so an invalid sudoers file is never left behind. The rule names the user who ran `sudo` (else the user logged in at the console), never root. `lidguard passwordless off` removes the file, and `lidguard uninstall` removes it with everything else.

## How the guard decides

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

## Configuration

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

Example:

```sh
printf 'BATTERY_HOT_C=43\nMAX_HOURS=8\n' | sudo tee /etc/lidguard.conf
sudo chmod 644 /etc/lidguard.conf
/usr/local/libexec/lidguard-guard config      # what the guard will use, and any line it ignores
```

## Files

| Path | What |
| --- | --- |
| `/usr/local/libexec/lidguard-guard` | The guard, root-owned. |
| `/Library/LaunchDaemons/io.ivy.lidguard.guard.plist` | Runs the guard's loop from load, kept alive. |
| `/Library/LaunchDaemons/io.ivy.lidguard.reset.plist` | The independent reset job (see Uninstall). |
| `/var/db/lidguard/` | The state, the closed-lid temperature samples, a laptop marker, the lock. |
| `/var/log/lidguard.log` | The log, rotated at 1 MB into `.1`, `.2` and `.3`. |
| `/etc/lidguard.conf` | Optional configuration. |
| `/etc/sudoers.d/lidguard` | Only with passwordless on: lets your account run the guard without a password. |

## Uninstall

```sh
lidguard uninstall
```

This switches lid-closed running off, unloads both LaunchDaemons, and removes the guard, both plists, the state directory and the sudoers file. The guard does all of it (`lidguard-guard uninstall`), so with passwordless on it asks for no password; otherwise it asks once. It leaves the log and `/etc/lidguard.conf` (if you made one); delete them by hand if you like. With a checkout, `sudo make uninstall` does the same and removes the files `make install` put under `PREFIX`.

**With Homebrew, run `lidguard uninstall` before `brew uninstall lidguard`.** A Homebrew formula has no uninstall hook, so `brew uninstall` cannot switch anything off or remove a LaunchDaemon. lidguard is built so that forgetting is still safe:

- The guard runs from its own root-owned copy in `/usr/local/libexec`, not from the Homebrew prefix, so removing the formula leaves the guard working: it still switches lid-closed running off on every rule and at the timer.
- `lidguard install` also loads a second, independent job, `io.ivy.lidguard.reset`. It uses only `/bin/sh` and `/usr/bin/pmset`, runs at every boot and every 5 minutes, and sets `pmset -a disablesleep 0` whenever the guard or its plist is gone. If the guard is deleted by hand, or a removal goes half way, the Mac can sleep again at the next boot at the latest. When the guard is in place the reset job does nothing. It keeps launchd's `StartInterval`: it is a backstop, so a run that comes a minute or two late (launchd coalesces interval timers) does no harm there, unlike in the guard.

To remove a leftover reset job by hand:

```sh
sudo launchctl bootout system/io.ivy.lidguard.reset
sudo rm /Library/LaunchDaemons/io.ivy.lidguard.reset.plist
```

## Limitations

- **Apple silicon and Intel read heat differently.** On Apple silicon, `powermetrics` reports Apple's thermal pressure level, the same scale macOS uses to throttle. `pmset -g therm` reports nothing useful there, so it is not used as a stand-in: if powermetrics fails, the reading is missing and the fail-safe applies. On Intel, recent macOS versions also report a pressure level through powermetrics; where they do not, the guard falls back to `pmset -g therm`: no recorded warning and a CPU speed limit of 100 is Nominal, a speed limit under 100 is Moderate, at or under `INTEL_SPEED_HEAVY_PCT` is Heavy, a thermal warning level of 1 to 4 is Heavy, and 5 or more is treated as Trapping. The Intel fallback was built from documented output formats and has not yet been checked on Intel hardware.
- **The battery temperature is the battery's, not the CPU's.** It rises slower than the processor, which is why thermal pressure is watched too.
- **Desktops** (Mac mini, iMac, Mac Studio, Mac Pro) have no battery or lid. The battery and lid rules are skipped and only the thermal rules, the fail-safe and the timer apply. `lidguard on` on a desktop simply keeps it from sleeping, which `caffeinate` may do more simply. A desktop on a UPS reads as on battery, but has no internal charge to watch.
- **Readings every 30 seconds** (`INTERVAL_SECONDS`). A fast change can run for up to one interval (plus any window) before the guard acts.
- **Notifications** go to the user logged in at the console. At the login window, or with no one logged in, the guard logs only.
- **The guard needs the system's tools**: `pmset`, `ioreg`, `powermetrics`, `sysctl`, `launchctl` and `osascript` at their usual paths.

## How it differs from caffeinate and Amphetamine

`caffeinate` holds a power assertion that stops idle sleep while it runs. On a MacBook, closing the lid still sleeps the Mac unless it is in clamshell mode (mains power and an external display), because the lid close is not idle sleep. lidguard uses `pmset disablesleep 1`, which keeps the Mac running with the lid closed on any power source.

Amphetamine and similar menu-bar apps manage power assertions with a graphical interface, schedules and triggers. lidguard is a small command-line tool with no app and no menu bar. What it adds is the root guard: it watches heat, charge, a warming closed lid and its own sensors, switches lid-closed running off when any of them goes wrong or its timer ends, and resets the setting at every boot.

Use `caffeinate` when the lid stays open or you have a clamshell set-up. Use lidguard when you want the lid closed and want something watching while it is.

## Development

```sh
brew install bats-core shellcheck
make test     # the bats suite, against fakes; no root, nothing on the real Mac changes
make lint     # shellcheck every script and plutil the plist templates
```

The scripts are plain bash 3.2, the version macOS ships at `/bin/bash`. Every system command and path is overridable through an environment variable, which is how the suite runs entirely inside a temporary directory: `LIDGUARD_PMSET`, `LIDGUARD_IOREG`, `LIDGUARD_POWERMETRICS`, `LIDGUARD_OSASCRIPT`, `LIDGUARD_LAUNCHCTL`, `LIDGUARD_SUDO`, `LIDGUARD_SYSCTL`, `LIDGUARD_SYSADMINCTL`, `LIDGUARD_SLEEP`, `LIDGUARD_VISUDO`, `LIDGUARD_SUDOERS`, `LIDGUARD_CONSOLE`, `LIDGUARD_CONF`, `LIDGUARD_STATE_DIR`, `LIDGUARD_LOG`, `LIDGUARD_LOG_MAX_BYTES`, `LIDGUARD_GUARD`, `LIDGUARD_PLIST`, `LIDGUARD_RESET_PLIST`, `LIDGUARD_OWNER`, `LIDGUARD_GROUP`, `LIDGUARD_TRUST_UID` and `LIDGUARD_NOW`. `LIDGUARD_ALLOW_NONROOT` lets the guard run without root for tests, and `LIDGUARD_LOOP_MAX` ends the loop after that many passes. The guard drops every `LIDGUARD_*` variable when it runs as root, so none of these reach a real install, whoever starts it.

The fakes live in `test/fakes`, the fixtures in `test/fixtures` (see its README for which were captured from a real Mac). CI runs lint and the suite on `macos-latest`.

`guard_rules.bats` and `guard_safety.bats` hold the scenarios pass by pass, 30 seconds apart, the way the loop runs the guard. `guard_loop.bats` covers the loop itself (the interval, failed passes, SIGTERM), `kick`, `check-reset` and the argument checks; `passwordless.bats` the sudoers file and every CLI root action through `sudo -n`.

## Licence

MIT. See [LICENSE](LICENSE). To report a security problem, see [SECURITY.md](SECURITY.md).
