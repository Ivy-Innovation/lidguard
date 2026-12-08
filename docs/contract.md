# The lidguard contract

What a program that drives lidguard (the menu-bar app, a dashboard, a script) may rely on. The CLI is the interface: run `lidguard`, read its JSON and its exit codes, and never read lidguard's files. The JSON Schemas in [schema/](schema/) are the source of truth; this page explains them.

| Document | Printed by | Schema |
| --- | --- | --- |
| `lidguard-status/1` | `lidguard status --json` | [schema/lidguard-status.schema.json](schema/lidguard-status.schema.json) |
| `lidguard-history/1` | `lidguard history --json [--since D] [--step S]` | [schema/lidguard-history.schema.json](schema/lidguard-history.schema.json) |

Examples that validate against them are in [examples/](examples/), and the test suite validates every document the CLI prints in its scenarios against the schemas.

## Rules for readers

- **Check `schema` first.** A reader built for `lidguard-status/1` refuses any other value rather than guessing. Both schemas are closed (`additionalProperties: false`), so adding or changing a field is a new schema name (`/2`), shipped in a release that says so in the changelog. The `thresholds.values` map is the one open set: a new config key may appear in it without a new schema.
- **Instants** are UTC strings to the second (`2026-12-08T06:30:12Z`) in `lidguard-status/1`. In `lidguard-history/1` the series use `t`, whole seconds since 1970 UTC, to keep the documents small; its `from`, `to` and `generated_at` are instants.
- **Units** are in the data. Each number reading in status is `{ "value", "unit", "status" }` (`C`, `%`); history names carry them (`battery_c`, `charge_pct`, `fan_rpm`) and its `units` object repeats them.
- **Null means not known**, never zero. A reading's `status` says why (`ok`, `absent`, `unread`, `skipped`, `no-data`).
- **The guard decides.** Nothing here is a reader's to act on except through the CLI's verbs. A reader may predict a refusal from the readings and thresholds to grey out a control, but the guard's answer stands.

## `lidguard status --json`

Runs as the user, asks for no password and changes nothing. It takes about a quarter of a second on an M1 Max (it reads the guard's last pass, `pmset -g`, `launchctl print`, the screen-lock setting, the config and the fans), so polling it every 5 s is fine.

| Exit | Meaning |
| --- | --- |
| 0 | A document on stdout. |
| 2 | A document on stdout, and the guard is not installed (`guard.installed` false, `guard.health` `not-installed`). |
| 64 | Usage: an unknown option. Nothing on stdout. |

What the fields mean, beyond the schema's own descriptions:

- **`on`, `mode`, `since`, `until`**: `on` is true when a valid lidguard state is in place and sleep reads disabled. `until` is the timer's end in timed mode. A `timed` mode whose `until` has passed reads `on` until the guard's next pass switches it off (at most one interval).
- **`readings`** are the guard's latest pass, not a fresh read: thermal pressure needs root (`powermetrics`), and the guard reads every interval anyway. `readings.at` and `readings.age_s` say how fresh they are. While lid-closed running is off, the guard still records readings every pass when `HISTORY=1` (the default), with thermal pressure from the system's own pressure notification (`source: "notify"`) instead of `powermetrics`; see "The cost of recording while off" in the README.
- **`guard.health`**: `ok` when the loop is loaded, running and its last pass is no older than three intervals (90 s by default); `stale` when it is older; `not-running` when launchd has the job but no process; `no-heartbeat` when no pass is recorded yet; `not-installed`. A reader that shows readings should show their age with them and treat `stale` as a fault while on.
- **`last_off`** survives until the next switch-off replaces it, so a reader keeps its own acknowledgement. `trip` is true for the seven safety rules (`thermal-critical`, `battery-hot`, `battery-low`, `thermal-heavy`, `battery-warm`, `lid-warming`, `unread`), false for `timer`, `asked` (`lidguard off`), `external` (sleep enabled by hand), `restart` (an open-ended mode does not survive a restart) and `corrupt` (an unreadable state file).
- **`refused`** is the guard's last refusal to switch on since the last successful one (a successful `on` clears it). The CLI's own refusal over the screen lock is not in it: that is exit 1 from `lidguard on` with the reason on stderr, and `lock` says what the setting is.
- **`thresholds`** lists every config key with the value in force, its default and its range (the guard's own table), and `notes` lists the lines of `/etc/lidguard.conf` the guard did not take.
- **`fans`**: see [Fans](#fans).
- **`history`**: whether recording is on, the file, the oldest and newest record, and the bytes on disk across the rotated files.

## `lidguard history --json`

```sh
lidguard history --json                      # the last 24 h, every pass
lidguard history --json --since 7d --step 5m # a week in 5-minute buckets
```

| Option | Values | Default |
| --- | --- | --- |
| `--since` | `Nm`, `Nh` or `Nd`, whole numbers, 1 minute to 30 days | `24h` |
| `--step` | `raw` (every pass), `1m`, `5m`, `15m`, `1h` | `raw` |

Exit 0 with a document (an empty `samples` when nothing is recorded yet), 64 on a usage error with nothing on stdout. It runs as the user and reads the history files the guard writes; a week of passes at 30 s is about 20,000 samples, so a chart over days should pass `--step`.

- **`samples`** are oldest first. Without a step, each is one pass (`n` 1). With a step, each is a bucket `[t, t + step_s)` aligned to the epoch, `n` passes in it, folded towards safety: the worst thermal level, the highest battery temperature and fan speeds, the lowest charge, `on` and `sleep_disabled` true if any pass had them, and the last pass's power source and lid.
- **`events`** are never downsampled: `on` (with the mode and timer), `off` (with the reason, `trip`, and the guard's detail), `refused`, `reset` (sleep found disabled with lidguard off, and enabled again), and `fan` (`manual` with the speed and its expiry, or `auto` with why and whether the SMC took it).
- **`summary`** covers every pass in the range before any step: min, max and mean of the battery temperature, charge and each fan, passes at each thermal level, passes while on, trips and switch-offs, and how many malformed lines were skipped.

## Fans

`lidguard fan` shows the fans; `lidguard fan RPM` holds every fan at RPM (each clamped to its own minimum and maximum); `lidguard fan auto` gives them back to the Mac. Both changes run the guard's `fan` subcommand as root, through `sudo -n` with passwordless on.

| Exit of `lidguard fan auto` or `lidguard fan RPM` | Meaning |
| --- | --- |
| 0 | Done; stdout says what each fan was set to. |
| 1 | The SMC did not take it (stderr says which fan). For `auto`, the guard tries again every pass. |
| 2 | Refused: `FAN_CONTROL` is 0, the fans are not readable, this Mac is unsupported, the helper is missing or not root-owned, or the Mac is hot (thermal pressure Heavy or worse, or the battery at or over the warm mark). Stderr says which. |
| 64 | Usage: RPM is not a whole number of at most five digits. |

`fans.control` in status says which of these applies before a reader offers the control: `ready` is the only state in which `lidguard fan RPM` can succeed. `fans.held` is set while lidguard holds the fans, with the instant the hold ends. A fan whose `mode` is `manual` while `held` is null is held by something else (another fan tool); lidguard leaves it alone.

The guard gives every fan back to automatic, and logs and records it, when a hold expires (`FAN_HOLD_MINUTES`, 30 by default, unless renewed by asking again), when lid-closed running switches off for any reason, on heat (as above), when the fans, the thermal pressure or a laptop's battery temperature cannot be read, when `FAN_CONTROL` is set back to 0, when its loop starts (so at every boot), and on `lidguard uninstall`. A release the SMC does not take stays owed, and `held` stays set, until it does. The `fan` events' `reason` says which: `asked`, `expired`, `off`, `heat`, `unread`, `disabled`, `boot`, `uninstall`, or `outside` (the fans read automatic again without lidguard, and the hold was dropped without a write).

## Files (not part of the contract)

For the record, and for debugging only; a reader must not open them, and their format may change in any release:

| Path | What |
| --- | --- |
| `/var/db/lidguard/history.jsonl` and `history.N.jsonl` | One JSON line per pass and per event, rotated daily and by size, kept `HISTORY_DAYS`. |
| `/var/db/lidguard/last-pass.json` | The latest pass, the source of `readings`. |
| `/var/db/lidguard/last-off`, `last-refused` | The source of `last_off` and `refused`. |
| `/var/db/lidguard/fan` | The fan hold: the speed and its expiry. |
