#!/usr/bin/env bats
# The two safety paths: the reset after a reboot, a crash or a bad state, and the fail-safe on readings the guard
# cannot take. Plus arming refusals, the read-back and the lock between passes.

load helper

setup() {
  setup_sandbox
}

tick_at() {
  at "$1"
  run "$GUARD" tick
}

# ---- reset: reboot, crash, corrupt state

@test "no state and sleep disabled (a crash or a manual pmset): reset to 0 and notify" {
  reads pm=sleep-disabled
  tick_at 0
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'RESET: sleep was disabled (read 1) with lid-closed running off' "$LIDGUARD_LOG"
  [ "$(notification_text)" = "Sleep was disabled without lidguard asking for it. It is enabled again." ]
}

@test "no state and sleep enabled: nothing runs, nothing is logged" {
  tick_at 0
  [ "$status" -eq 0 ]
  [ -z "$(pm_actions)" ]
  [ ! -s "$LIDGUARD_LOG" ]
}

@test "an unreadable sleep setting with nothing armed still sets disablesleep 0" {
  reads pm=garbled
  tick_at 0
  [ "$(pm_actions)" = "pmset -a disablesleep 0" ]
}

@test "a corrupt state file is treated as off, removed and reset" {
  arm_now 3600
  printf 'mode=timed\nsince=1800000000\ndeadline=$(reboot)\n' >"$LIDGUARD_STATE_DIR/state"
  tick_at 30
  [ "$(sleep_disabled)" = 0 ]
  [ ! -f "$LIDGUARD_STATE_DIR/state" ]
  grep -q 'state file is unreadable or corrupt' "$LIDGUARD_LOG"
}

@test "a state with an unknown key is corrupt" {
  arm_now 3600
  echo "extra=1" >>"$LIDGUARD_STATE_DIR/state"
  tick_at 30
  [ "$(sleep_disabled)" = 0 ]
}

@test "a state with no mode, garbage bytes or an empty file is corrupt" {
  for body in 'since=1800000000' 'garbage' '' 'mode=forever
since=1800000000'; do
    arm_now 3600
    printf '%s\n' "$body" >"$LIDGUARD_STATE_DIR/state"
    tick_at 30
    [ "$(sleep_disabled)" = 0 ]
  done
}

@test "a state that is a directory or a link is corrupt" {
  arm_now 3600
  rm -f "$LIDGUARD_STATE_DIR/state"
  ln -s /etc/hosts "$LIDGUARD_STATE_DIR/state"
  tick_at 30
  [ "$(sleep_disabled)" = 0 ]
}

@test "a reboot clears an indefinite mode: stale boot session resets to 0" {
  arm_now indefinite
  [ "$(state_value boot)" = BOOT-A ]
  echo BOOT-B >"$FAKE_DIR/boot-id"
  tick_at 30
  [ "$(sleep_disabled)" = 0 ]
  [ ! -f "$LIDGUARD_STATE_DIR/state" ]
  grep -q 'the Mac restarted since lid-closed running was switched on until further notice' "$LIDGUARD_LOG"
}

@test "an unreadable boot session clears an indefinite mode" {
  arm_now indefinite
  rm -f "$FAKE_DIR/boot-id"
  tick_at 30
  [ "$(sleep_disabled)" = 0 ]
}

@test "the boot time stands in when the boot session uuid is missing" {
  rm -f "$FAKE_DIR/boot-id"
  echo '{ sec = 1796238339, usec = 913034 } Wed Dec  2 21:05:39 2026' >"$FAKE_DIR/boottime"
  arm_now indefinite
  [ "$(state_value boot)" = boottime-1796238339 ]
  tick_at 30
  [ "$(sleep_disabled)" = 1 ]
}

@test "arming indefinitely is refused when no boot session can be read" {
  rm -f "$FAKE_DIR/boot-id"
  run "$GUARD" arm indefinite
  [ "$status" -eq 2 ]
  [ "$(sleep_disabled)" = 0 ]
}

@test "a timed mode with a live deadline survives a reboot" {
  arm_now 7200
  echo BOOT-B >"$FAKE_DIR/boot-id"
  tick_at 600
  [ "$(sleep_disabled)" = 1 ]
}

@test "a timed mode whose deadline passed while the Mac was off ends at boot" {
  arm_now 600
  echo BOOT-B >"$FAKE_DIR/boot-id"
  tick_at 4000
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'OFF (timer)' "$LIDGUARD_LOG"
}

@test "sleep enabled outside lidguard while armed ends the mode instead of fighting it" {
  arm_now 7200
  reads pm=sleep-enabled
  tick_at 30
  [ ! -f "$LIDGUARD_STATE_DIR/state" ]
  [ -z "$(pm_actions)" ]
  grep -q 'sleep was enabled outside lidguard' "$LIDGUARD_LOG"
}

@test "a read-back that still shows 1 after switching off exits 1, and the next pass tries again" {
  arm_now 7200
  touch "$FAKE_DIR/pmset-stuck"
  reads battery=46c
  tick_at 30
  [ "$status" -eq 1 ]
  [ "$(sleep_disabled)" = 1 ]
  grep -q 'ERROR: disablesleep still reads 1' "$LIDGUARD_LOG"
  [[ "$(notification_text)" == "Lid-closed running could not be switched off"* ]]
  rm -f "$FAKE_DIR/pmset-stuck"
  clear_actions
  tick_at 60
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'RESET' "$LIDGUARD_LOG"
}

# ---- fail-safe: readings the guard cannot take

@test "thermal pressure unreadable for 60 s (three passes) switches off" {
  arm_now 7200
  reads thermal=none
  tick_at 30
  [ "$(sleep_disabled)" = 1 ]
  tick_at 60
  [ "$(sleep_disabled)" = 1 ]
  tick_at 90
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'OFF (unread): could not read thermal-pressure for 60 s' "$LIDGUARD_LOG"
  [ "$(notification_text)" = "Lid-closed running switched off: could not read thermal-pressure for 60 s" ]
}

@test "a reading that comes back inside the window resets the fail-safe" {
  arm_now 7200
  reads thermal=none
  tick_at 30
  tick_at 60
  reads thermal=nominal
  tick_at 90
  reads thermal=none
  tick_at 120
  tick_at 150
  [ "$(sleep_disabled)" = 1 ]
  tick_at 180
  [ "$(sleep_disabled)" = 0 ]
}

@test "garbled powermetrics output counts as unreadable on Apple silicon" {
  arm_now 7200
  reads thermal=garbled
  tick_at 30
  tick_at 60
  tick_at 90
  grep -q 'OFF (unread): could not read thermal-pressure' "$LIDGUARD_LOG"
}

@test "an unreadable battery temperature on a laptop trips the fail-safe" {
  arm_now 7200
  reads battery=notemp
  tick_at 30
  tick_at 60
  tick_at 90
  grep -q 'OFF (unread): could not read battery-temperature' "$LIDGUARD_LOG"
}

@test "a laptop whose battery and lid stop answering is not taken for a desktop" {
  arm_now 7200
  reads battery=empty lid=empty batt=desktop
  tick_at 30
  tick_at 60
  tick_at 90
  grep -q 'OFF (unread): could not read battery-temperature lid' "$LIDGUARD_LOG"
}

@test "an unreadable lid on a laptop trips the fail-safe" {
  arm_now 7200
  reads lid=none
  for t in 30 60 90; do tick_at "$t"; done
  grep -q 'OFF (unread): could not read lid' "$LIDGUARD_LOG"
}

@test "an unreadable power source trips the fail-safe" {
  arm_now 7200
  reads batt=garbled
  for t in 30 60 90; do tick_at "$t"; done
  grep -q 'OFF (unread): could not read power-source' "$LIDGUARD_LOG"
}

@test "an unreadable charge on battery trips the fail-safe" {
  reads batt=battery
  arm_now 7200
  reads batt=battery-nopct
  for t in 30 60 90; do tick_at "$t"; done
  grep -q 'OFF (unread): could not read charge' "$LIDGUARD_LOG"
}

@test "an unreadable sleep setting while armed trips the fail-safe" {
  arm_now 7200
  reads pm=garbled
  for t in 30 60 90; do tick_at "$t"; done
  grep -q 'OFF (unread): could not read sleep-setting' "$LIDGUARD_LOG"
  [ "$(pm_actions | tail -n 1)" = "pmset -a disablesleep 0" ]
}

@test "UNREAD_SECONDS sets the fail-safe window" {
  write_conf UNREAD_SECONDS=120
  arm_now 7200
  reads thermal=none
  for t in 30 60 90 120; do tick_at "$t"; done
  [ "$(sleep_disabled)" = 1 ]
  tick_at 150
  [ "$(sleep_disabled)" = 0 ]
}

# ---- arming

@test "arm refuses when a reading is missing, and changes nothing" {
  reads thermal=none
  run "$GUARD" arm 3600
  [ "$status" -eq 2 ]
  [[ "$output" == *"refused: cannot read: thermal-pressure"* ]]
  [ "$(sleep_disabled)" = 0 ]
  [ ! -f "$LIDGUARD_STATE_DIR/state" ]
  grep -q 'REFUSED on: cannot read: thermal-pressure' "$LIDGUARD_LOG"
}

@test "arm refuses on Heavy, Trapping, a warm or hot battery and a low charge on battery" {
  for r in thermal=heavy thermal=trapping thermal=sleeping battery=42c battery=46c 'batt=battery-15'; do
    setup_sandbox
    reads "$r"
    run "$GUARD" arm 3600
    [ "$status" -eq 2 ]
    [ "$(sleep_disabled)" = 0 ]
  done
}

@test "arm accepts 41 C, Moderate pressure and 15% on mains" {
  reads battery=41c thermal=moderate batt=mains-15
  run "$GUARD" arm 3600
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 1 ]
}

@test "arm bounds the duration to 60 s and MAX_HOURS" {
  run "$GUARD" arm 59
  [ "$status" -eq 2 ]
  run "$GUARD" arm 43201
  [ "$status" -eq 2 ]
  run "$GUARD" arm 43200
  [ "$status" -eq 0 ]
  write_conf MAX_HOURS=2
  run "$GUARD" arm 7201
  [ "$status" -eq 2 ]
  run "$GUARD" arm abc
  [ "$status" -eq 64 ]
  run "$GUARD" arm
  [ "$status" -eq 64 ]
}

@test "arm writes the state and the deadline" {
  arm_now 5400
  [ "$(state_value mode)" = timed ]
  [ "$(state_value deadline)" = $((T0 + 5400)) ]
  [ "$(state_value since)" = "$T0" ]
}

@test "arm leaves nothing on when pmset does not take disablesleep 1" {
  touch "$FAKE_DIR/pmset-stuck"
  run "$GUARD" arm 3600
  [ "$status" -eq 1 ]
  [ ! -f "$LIDGUARD_STATE_DIR/state" ]
  [ "$(sleep_disabled)" = 0 ]
}

@test "disarm switches off, clears the state and does not notify" {
  arm_now 3600
  run "$GUARD" disarm
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
  [ ! -f "$LIDGUARD_STATE_DIR/state" ]
  [ ! -f "$FAKE_DIR/notifications" ]
  grep -q 'OFF (asked)' "$LIDGUARD_LOG"
}

@test "disarm reports failure when pmset does not take it" {
  arm_now 3600
  touch "$FAKE_DIR/pmset-stuck"
  run "$GUARD" disarm
  [ "$status" -eq 1 ]
  [ ! -f "$LIDGUARD_STATE_DIR/state" ]
}

@test "re-arming replaces the deadline" {
  arm_now 3600
  at 600
  arm_now 600
  [ "$(state_value deadline)" = $((T0 + 1200)) ]
}

@test "the guard refuses to run as a normal user without the test switch" {
  unset LIDGUARD_ALLOW_NONROOT
  run "$GUARD" tick
  [ "$status" -eq 64 ]
  [[ "$output" == *"runs as root"* ]]
}

# ---- the lock between a pass and an arm

@test "a pass skips while a live process holds the lock" {
  arm_now 7200
  sleep 30 &
  local holder=$!
  mkdir "$LIDGUARD_STATE_DIR/lock"
  echo "$holder" >"$LIDGUARD_STATE_DIR/lock/pid"
  reads battery=46c
  tick_at 30
  kill "$holder"
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 1 ]
  grep -q 'holds the lock; this pass is skipped' "$LIDGUARD_LOG"
}

@test "a lock left by a dead process is taken over" {
  arm_now 7200
  mkdir "$LIDGUARD_STATE_DIR/lock"
  echo 999999 >"$LIDGUARD_STATE_DIR/lock/pid"
  reads battery=46c
  tick_at 30
  [ "$(sleep_disabled)" = 0 ]
  [ ! -d "$LIDGUARD_STATE_DIR/lock" ]
}
