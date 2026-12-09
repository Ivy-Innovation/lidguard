#!/usr/bin/env bats
# The lidguard command: durations, the screen-lock check, on, off, status, and the end-to-end path through the
# installed guard (all against fakes in the sandbox).

load helper

setup() {
  setup_sandbox
}

install_it() {
  run "$CLI" install
  [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }
  clear_actions
}

@test "usage: unknown verbs and extra arguments exit 64" {
  run "$CLI" frobnicate
  [ "$status" -eq 64 ]
  run "$CLI" on 2h extra
  [ "$status" -eq 64 ]
  run "$CLI" --help
  [ "$status" -eq 64 ]
}

@test "version" {
  run "$CLI" version
  [ "$output" = "lidguard 0.2.2" ]
  run "$GUARD" version
  [ "$output" = "lidguard-guard 0.2.2" ]
}

@test "durations: 90m, 2h, 8h, 1h30m and 2m become seconds for the guard" {
  install_it
  local d want
  for d in 90m:5400 2h:7200 8h:28800 1h30m:5400 2m:120 012m:720; do
    clear_actions
    run "$CLI" on "${d%%:*}"
    [ "$status" -eq 0 ]
    want="sudo $LIDGUARD_GUARD arm ${d#*:}"
    [ "$(cat "$FAKE_DIR/sudo-calls")" = "$want" ]
  done
}

@test "bad durations are refused before anything runs" {
  install_it
  local d
  for d in abc 90 0m 0h 0h0m -5m 5s m h 1m30h 2hh 1.5h '2 h' "\$(id)"; do
    run "$CLI" on "$d"
    [ "$status" -eq 64 ]
    [ ! -f "$FAKE_DIR/sudo-calls" ]
  done
}

@test "a duration over MAX_HOURS is refused by the guard" {
  install_it
  run "$CLI" on 13h
  [ "$status" -eq 2 ]
  [[ "$output" == *"1 minute to 12 hours"* ]]
  [ "$(sleep_disabled)" = 0 ]
}

@test "on without a duration is indefinite" {
  install_it
  run "$CLI" on
  [ "$status" -eq 0 ]
  [ "$(state_value mode)" = indefinite ]
  [[ "$output" == *"until 'lidguard off' or the next restart"* ]]
}

@test "on refuses when the guard is not installed, and changes nothing" {
  run "$CLI" on 2h
  [ "$status" -eq 1 ]
  [[ "$output" == *"the guard is not installed"* ]]
  [ ! -f "$FAKE_DIR/sudo-calls" ]
  [ "$(sleep_disabled)" = 0 ]
}

@test "on refuses when the guard plist exists but launchd has not loaded it" {
  install_it
  rm -f "$FAKE_DIR/launchctl-loaded"
  run "$CLI" on 2h
  [ "$status" -eq 1 ]
}

@test "screen lock with a 300 s delay, not interactive: refused" {
  install_it
  reads lock=300
  run "$CLI" on 2h
  [ "$status" -eq 1 ]
  [[ "$output" == *"the screen locks only 300 s after the display turns off"* ]]
  [[ "$output" == *"not switched on"* ]]
  [ ! -f "$FAKE_DIR/sudo-calls" ]
}

@test "screen lock off or unreadable: refused" {
  install_it
  reads lock=off
  run "$CLI" on 2h
  [ "$status" -eq 1 ]
  [[ "$output" == *"the screen lock is off"* ]]
  reads lock=garbled
  run "$CLI" on 2h
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not be read"* ]]
}

@test "screen lock delay of 5 s is refused too: only immediate passes" {
  install_it
  reads lock=5
  run "$CLI" on 2h
  [ "$status" -eq 1 ]
}

@test "interactive: accepting the offer sets the lock to immediate and switches on" {
  install_it
  reads lock=300
  export LIDGUARD_INTERACTIVE=1
  run bash -c 'echo y | "$0" on 2h' "$CLI"
  [ "$status" -eq 0 ]
  grep -q 'sysadminctl -screenLock immediate -password -' "$FAKE_DIR/actions"
  [ "$(sleep_disabled)" = 1 ]
}

@test "interactive: declining the offer refuses" {
  install_it
  reads lock=300
  export LIDGUARD_INTERACTIVE=1
  run bash -c 'echo n | "$0" on 2h' "$CLI"
  [ "$status" -eq 1 ]
  [ "$(sleep_disabled)" = 0 ]
}

@test "REQUIRE_IMMEDIATE_LOCK=0 warns and carries on" {
  install_it
  write_conf REQUIRE_IMMEDIATE_LOCK=0
  reads lock=300
  run "$CLI" on 2h
  [ "$status" -eq 0 ]
  [[ "$output" == *"carrying on"* ]]
  [ "$(sleep_disabled)" = 1 ]
}

@test "on passes the guard's refusal through" {
  install_it
  reads thermal=heavy
  run "$CLI" on 2h
  [ "$status" -eq 2 ]
  [[ "$output" == *"refused: thermal pressure is Heavy"* ]]
}

@test "off disarms through the guard" {
  install_it
  run "$CLI" on 2h
  run "$CLI" off
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
  grep -q "^sudo $LIDGUARD_GUARD disarm$" "$FAKE_DIR/sudo-calls"
}

@test "off without the guard installed still enables sleep" {
  reads pm=sleep-disabled
  run "$CLI" off
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
}

@test "status: off, not installed" {
  run "$CLI" status
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "off: closing the lid sleeps the Mac" ]]
  [[ "$output" == *"guard: not installed"* ]]
}

@test "status with no verb" {
  run "$CLI"
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "off: closing the lid sleeps the Mac" ]]
}

@test "status: on with a timer shows the end time and minutes left" {
  install_it
  run "$CLI" on 90m
  at 1800
  run "$CLI" status
  [[ "${lines[0]}" == "ON: the Mac keeps running with the lid closed until $(date -r $((T0 + 5400)) '+%H:%M') (60 min left)" ]]
  [[ "$output" == *"guard: installed"* ]]
  [[ "$output" == *"guard log"* ]]
}

@test "status: sleep disabled without a lidguard state says so" {
  reads pm=sleep-disabled
  run "$CLI" status
  [[ "${lines[0]}" == "ON without a lidguard state"* ]]
}

@test "status: unreadable pmset" {
  reads pm=none
  run "$CLI" status
  [[ "${lines[0]}" == "unknown: could not read the sleep setting from pmset" ]]
}

@test "end to end: install, on 2m, passes, timer expiry, status off" {
  install_it
  run "$CLI" on 2m
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 1 ]
  at 30
  run "$LIDGUARD_GUARD" tick
  grep -q 'pass: thermal=Nominal' "$LIDGUARD_LOG"
  at 120
  run "$LIDGUARD_GUARD" tick
  [ "$(sleep_disabled)" = 0 ]
  run "$CLI" status
  [[ "${lines[0]}" == "off: closing the lid sleeps the Mac" ]]
  [[ "$output" == *"OFF (timer)"* ]]
}

@test "the CLI works through a symlink, as Homebrew links it" {
  mkdir -p "$BATS_TEST_TMPDIR/linkbin"
  ln -s "$CLI" "$BATS_TEST_TMPDIR/linkbin/lidguard"
  run "$BATS_TEST_TMPDIR/linkbin/lidguard" install
  [ "$status" -eq 0 ]
  [ -x "$LIDGUARD_GUARD" ]
}
