# Contributing to lidguard

Thank you for helping. lidguard runs a root job that decides whether a closed MacBook may keep running, so changes are held to a high bar for safety.

## Before you start

- For anything bigger than a small fix, open an issue first and describe the problem and the change you have in mind.
- Report security problems privately, never in an issue. See [SECURITY.md](SECURITY.md).

## Working on it

```sh
brew install bats-core shellcheck check-jsonschema
make          # build the fan helper
make test     # the bats suite, against fakes; nothing on your Mac changes
make lint     # shellcheck, plist checks, the helper with warnings as errors
swift test --package-path app/macos   # the menu-bar app's unit tests
```

The scripts are plain bash 3.2, the version macOS ships at `/bin/bash`. Keep them that way: no bash 4 features, no new dependencies.

## What a change needs

- Tests for every behaviour it adds or changes. A change to a safety rule needs a scenario in `test/guard_rules.bats` or `test/guard_safety.bats` that fails without it.
- Every path that can switch lid-closed running on must have a path that switches it back off. When in doubt, the guard fails towards sleep.
- A change to `status --json` or `history --json` updates the schema in `docs/schema/`, its example and `docs/contract.md`.
- A line in `CHANGELOG.md` under Unreleased.
- `make lint` and `make test` pass. CI runs both on `macos-latest`.

If you changed anything the guard does, run `scripts/smoke-local.sh` on a real Mac (lid open, on mains) and say so in the pull request.

## Licence

By contributing you agree that your contribution is licensed under the [MIT licence](LICENSE).
