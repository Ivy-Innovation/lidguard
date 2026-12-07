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

Physical safety issues (a rule that fails to switch off when it should) are in scope too; report them the same way if they could put a Mac at risk.
