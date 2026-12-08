# Security policy

lidguard installs a LaunchDaemon that runs as root and changes power settings, so we treat security reports seriously.

## Reporting a vulnerability

Please report it privately through GitHub's private vulnerability reporting: open the repository's **Security** tab and choose **Report a vulnerability**. Do not open a public issue for a security problem.

Include the lidguard version (`lidguard version`), your macOS version and Mac model, what you did, what happened, and what you expected. A proof of concept helps.

We aim to acknowledge a report within five working days and to agree a disclosure date with you once a fix is ready.

## Supported versions

Only the latest release receives security fixes.

## What is in scope

- The root guard (`lidguard-guard`) and the LaunchDaemon plists it is installed with.
- The optional sudoers rule (`/etc/sudoers.d/lidguard`): anything that lets its user do more as root than the guard's own subcommands, or makes the guard accept an argument or environment it should refuse.
- Anything that lets a user without admin rights change what the root guard runs, reads or writes, or keep a Mac from sleeping when lidguard should have switched it off.
- Parsing of `/etc/lidguard.conf`, the state directory and the output of system commands.
- The fan helper (`lidguard-smc`) and the guard's `fan` subcommand: anything that lets a user hold a fan without `FAN_CONTROL=1`, outside the fan's own range, past `FAN_HOLD_MINUTES`, while the Mac is hot, or keeps a fan from going back to automatic when the guard says it does; anything that makes the guard run a helper that is not root-owned and closed to others.
- The history and status files, and `status --json` and `history --json`: anything a user can write that makes the root guard misbehave, or that the CLI turns into invalid JSON.

## The root subcommands and their arguments

With passwordless on, any program running as the granted user can run the guard as root with arguments of its choosing, so each subcommand takes exactly what it lists and refuses anything else with exit 64 before it acts:

| Subcommand | Arguments | Notes |
| --- | --- | --- |
| `arm` | a whole number of seconds (60 to `MAX_HOURS` hours), or `indefinite` | The guard's arm gate and every rule still apply. |
| `disarm`, `kick`, `status`, `check-reset`, `uninstall`, `config`, `config-spec`, `readings`, `loop`, `tick`, `version` | none | |
| `passwordless` | `on` or `off` | |
| `fan` | `auto`, or one to five digits | New in 0.2. Refused (exit 2) unless `FAN_CONTROL=1` is set in the root-owned `/etc/lidguard.conf`, the helper passes the guard's ownership checks, the fans read, the SMC has the keys a write needs, and the Mac is not hot. The speed is clamped to each fan's own minimum and maximum by the guard and again by the helper, and the hold ends by itself after `FAN_HOLD_MINUTES`. `auto` only ever gives fans back. |

The guard drops every `LIDGUARD_*` variable when it runs as root, and the sudoers rule resets the environment, so a caller cannot point the root guard at another helper, state directory or config. The helper's `set` refuses unless it runs as root and takes only a fan index of one digit and `auto` or one to five digits.

Physical safety issues (a rule that fails to switch off when it should) are in scope too; report them the same way if they could put a Mac at risk.
