#!/usr/bin/env bats
# A guard from another release than the command: Homebrew upgrades the command, not the guard's root-owned copy, so
# the CLI says so on stderr, once, with the command that updates it, and stays quiet when the two match or for output a
# program reads (status --json, version).

load helper
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  run "$CLI" install
  [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }
}

age_the_guard() {
  sed -i '' 's/^LIDGUARD_VERSION=.*/LIDGUARD_VERSION=0.0.9/' "$LIDGUARD_GUARD"
}

@test "the same release: no warning" {
  run --separate-stderr "$CLI" status
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

@test "an older guard: status, on, off and kick warn once, naming both releases and the fix" {
  age_the_guard
  version=$("$CLI" version | sed 's/^lidguard //')
  for args in status "on 1h" off kick "fan" "config FAN_CONTROL 1"; do
    # shellcheck disable=SC2086
    run --separate-stderr "$CLI" $args
    [ "$stderr" = "lidguard: the guard is 0.0.9 and this lidguard is $version; update the guard with: sudo lidguard install" ] || {
      echo "$args: $stderr" >&2
      return 1
    }
  done
}

@test "an older guard: status --json and version stay quiet" {
  age_the_guard
  run --separate-stderr "$CLI" status --json
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [[ "$output" == *'"version":"0.0.9"'* ]]
  run --separate-stderr "$CLI" version
  [ -z "$stderr" ]
}

@test "reinstalling puts this release's guard in place and the warning goes" {
  age_the_guard
  run "$CLI" install
  [ "$status" -eq 0 ]
  run --separate-stderr "$CLI" status
  [ -z "$stderr" ]
}
