#!/usr/bin/env bats
# The guard's loop (the LaunchDaemon's job): a pass, a sleep of INTERVAL_SECONDS, again; a failed pass never ends it;
# SIGTERM ends it at once and cleanly. Plus kick (one pass now) and the strict argument check.

load helper

setup() {
  setup_sandbox
}

passes() {
  grep -c 'pass: thermal=' "$LIDGUARD_LOG" || true
}

@test "loop runs a pass, sleeps the default 30 s, and repeats until the max-iterations hook" {
  arm_now 3600
  export LIDGUARD_LOOP_MAX=3
  run "$GUARD" loop
  [ "$status" -eq 0 ]
  [ "$(passes)" -eq 3 ]
  # a sleep between passes, none after the last
  [ "$(cat "$FAKE_DIR/sleeps")" = "$(printf 'sleep 30\nsleep 30')" ]
  grep -q 'loop: started, a pass every 30 s' "$LIDGUARD_LOG"
}

@test "loop sleeps INTERVAL_SECONDS from the config, read again before each sleep" {
  write_conf INTERVAL_SECONDS=10
  arm_now 3600
  printf 'printf "INTERVAL_SECONDS=15\\n" >"%s"\n' "$LIDGUARD_CONF" >"$FAKE_DIR/sleep-hook"
  export LIDGUARD_LOOP_MAX=3
  run "$GUARD" loop
  [ "$status" -eq 0 ]
  [ "$(passes)" -eq 3 ]
  [ "$(cat "$FAKE_DIR/sleeps")" = "$(printf 'sleep 10\nsleep 15')" ]
}

@test "INTERVAL_SECONDS is bounded to 10 to 60 like every other key" {
  write_conf INTERVAL_SECONDS=5
  run "$GUARD" config
  [[ "$output" == *"INTERVAL_SECONDS=30"* ]]
  [[ "$output" == *"INTERVAL_SECONDS 5 is outside 10 to 60"* ]]
  write_conf INTERVAL_SECONDS=61
  run "$GUARD" config
  [[ "$output" == *"INTERVAL_SECONDS=30"* ]]
  write_conf INTERVAL_SECONDS=x
  run "$GUARD" config
  [[ "$output" == *"INTERVAL_SECONDS=30"* ]]
  write_conf INTERVAL_SECONDS=60
  run "$GUARD" config
  [[ "$output" == *"INTERVAL_SECONDS=60"* ]]
}

@test "a pass that fails (pmset will not take the reset) is logged and the loop carries on" {
  reads pm=sleep-disabled
  touch "$FAKE_DIR/pmset-stuck"
  export LIDGUARD_LOOP_MAX=3
  run "$GUARD" loop
  [ "$status" -eq 0 ]
  [ "$(grep -c 'ERROR: could not enable sleep' "$LIDGUARD_LOG")" -eq 3 ]
  [ "$(grep -c 'loop: the pass failed (status 1)' "$LIDGUARD_LOG")" -eq 3 ]
  [ "$(grep -c . "$FAKE_DIR/sleeps")" -eq 2 ]
}

@test "a pass that dies on an error (its state directory is a file) does not end the loop" {
  arm_now 3600
  # the first sleep breaks the state directory, the second mends it: the middle pass dies, the last runs
  cat >"$FAKE_DIR/sleep-hook" <<HOOK
if [ -d "$LIDGUARD_STATE_DIR" ]; then mv "$LIDGUARD_STATE_DIR" "$SB/state.saved"; : >"$LIDGUARD_STATE_DIR"
else rm -f "$LIDGUARD_STATE_DIR"; mv "$SB/state.saved" "$LIDGUARD_STATE_DIR"; fi
HOOK
  export LIDGUARD_LOOP_MAX=3
  run "$GUARD" loop
  [ "$status" -eq 0 ]
  [ "$(grep -c 'loop: the pass failed' "$LIDGUARD_LOG")" -eq 1 ]
  [ "$(passes)" -eq 2 ]
  [ "$(sleep_disabled)" = 1 ]
}

@test "a pass that trips a rule switches off and the loop keeps watching" {
  arm_now 3600
  reads thermal=trapping
  export LIDGUARD_LOOP_MAX=2
  run "$GUARD" loop
  [ "$status" -eq 0 ]
  grep -q 'OFF (thermal-critical)' "$LIDGUARD_LOG"
  [ "$(sleep_disabled)" = 0 ]
  [ "$(grep -c . "$FAKE_DIR/sleeps")" -eq 1 ]
}

@test "a lock left by a killed pass is taken over by the next one" {
  arm_now 3600
  mkdir "$LIDGUARD_STATE_DIR/lock"
  echo 999999 >"$LIDGUARD_STATE_DIR/lock/pid"
  export LIDGUARD_LOOP_MAX=1
  run "$GUARD" loop
  [ "$(passes)" -eq 1 ]
  [ ! -d "$LIDGUARD_STATE_DIR/lock" ]
}

@test "SIGTERM during the sleep ends the loop at once, logged, with status 0" {
  unset LIDGUARD_SLEEP
  arm_now 3600
  "$GUARD" loop 3>&- &
  local pid=$! tries=50
  while [ "$tries" -gt 0 ] && [ "$(passes)" -lt 1 ]; do sleep 0.1; tries=$((tries - 1)); done
  [ "$(passes)" -eq 1 ]
  sleep 0.3
  # the loop's one child now is its sleep
  local child
  child=$(pgrep -P "$pid")
  [ -n "$child" ]
  local t0=$SECONDS
  kill -TERM "$pid"
  local rc=0
  wait "$pid" || rc=$?
  [ "$rc" -eq 0 ]
  [ $((SECONDS - t0)) -le 3 ]
  grep -q 'loop: stopped by SIGTERM' "$LIDGUARD_LOG"
  # nothing left sleeping on the loop's behalf
  sleep 0.2
  run kill -0 "$child"
  [ "$status" -ne 0 ]
}

@test "loop and tick need root without the test override" {
  unset LIDGUARD_ALLOW_NONROOT
  run "$GUARD" loop
  [ "$status" -eq 64 ]
  [[ "$output" == *"loop runs as root"* ]]
}

@test "kick runs one pass now and prints what it logged" {
  arm_now 3600
  at 30
  run "$GUARD" kick
  [ "$status" -eq 0 ]
  [[ "$output" == *"pass: thermal=Nominal"* ]]
}

@test "kick with nothing armed says so, and still resets a stray disablesleep" {
  run "$GUARD" kick
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to log"* ]]
  reads pm=sleep-disabled
  run "$GUARD" kick
  [ "$status" -eq 0 ]
  [[ "$output" == *"RESET: sleep was disabled"* ]]
  [ "$(sleep_disabled)" = 0 ]
}

@test "every subcommand refuses arguments it does not take" {
  local v
  for v in loop tick kick disarm status check-reset uninstall config readings version; do
    run "$GUARD" "$v" extra
    [ "$status" -eq 64 ]
  done
  run "$GUARD" arm
  [ "$status" -eq 64 ]
  run "$GUARD" arm 3600 extra
  [ "$status" -eq 64 ]
  run "$GUARD" arm "3600;id"
  [ "$status" -eq 64 ]
  run "$GUARD" passwordless
  [ "$status" -eq 64 ]
  run "$GUARD" passwordless maybe
  [ "$status" -eq 64 ]
  run "$GUARD" passwordless on extra
  [ "$status" -eq 64 ]
  run "$GUARD" --help
  [ "$status" -eq 64 ]
  run "$GUARD" ''
  [ "$status" -eq 64 ]
  [ "$(sleep_disabled)" = 0 ]
  [ -z "$(pm_actions)" ]
}

@test "the root status lists the job, the reset job, the interval, passwordless and the readings" {
  run "$CLI" install
  run "$GUARD" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"job=running"* ]]
  [[ "$output" == *"pid=4242"* ]]
  [[ "$output" == *"reset_job=loaded"* ]]
  [[ "$output" == *"interval=30"* ]]
  [[ "$output" == *"passwordless=off"* ]]
  [[ "$output" == *"readings=thermal=Nominal"* ]]
  [[ "$output" == *"missing=none"* ]]
}

@test "check-reset passes when a guard pass resets disablesleep during the wait" {
  echo "LIDGUARD_NOW=$T0 \"$GUARD\" tick" >"$FAKE_DIR/sleep-hook"
  run "$GUARD" check-reset
  [ "$status" -eq 0 ]
  [[ "$output" == *"check-reset: passed"* ]]
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'CHECK: disablesleep set to 1' "$LIDGUARD_LOG"
  grep -q 'RESET: sleep was disabled' "$LIDGUARD_LOG"
}

@test "check-reset with no pass in the bound fails and enables sleep itself" {
  run "$GUARD" check-reset
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAILED"* ]]
  [ "$(sleep_disabled)" = 0 ]
  # the bound is INTERVAL_SECONDS plus 20 s of one-second polls
  [ "$(grep -c '^sleep 1$' "$FAKE_DIR/sleeps")" -eq 50 ]
}

@test "check-reset refuses while lid-closed running is on, and changes nothing" {
  arm_now 3600
  run "$GUARD" check-reset
  [ "$status" -eq 2 ]
  [ "$(sleep_disabled)" = 1 ]
  [ -f "$LIDGUARD_STATE_DIR/state" ]
}
