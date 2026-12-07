#!/usr/bin/env bats
# The switch-off rules, one by one, while lid-closed running is on. The scenarios follow the 30 s passes of the
# LaunchDaemon; the first group mirrors the recorded ticks of the earlier private guard so the two agree.

load helper

setup() {
  setup_sandbox
}

tick_at() {
  at "$1"
  run "$GUARD" tick
}

@test "arm then timer: held until the deadline, off on it, then idle" {
  arm_now 3600
  [ "$(sleep_disabled)" = 1 ]
  tick_at 30
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 1 ]
  tick_at 3599
  [ "$(sleep_disabled)" = 1 ]
  [ -z "$(pm_actions)" ]
  tick_at 3600
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
  [ "$(pm_actions)" = "pmset -a disablesleep 0" ]
  grep -q 'OFF (timer): the timer ran out' "$LIDGUARD_LOG"
  [ "$(notification_text)" = "Lid-closed running switched off: the timer ran out" ]
  [ ! -f "$LIDGUARD_STATE_DIR/state" ]
  clear_actions
  tick_at 3630
  [ -z "$(pm_actions)" ]
}

@test "lid closed: display off once, then Trapping switches off and sleeps at once" {
  arm_now 7200
  reads lid=closed
  tick_at 30
  [ "$(pm_actions)" = "pmset displaysleepnow" ]
  clear_actions
  tick_at 60
  [ -z "$(pm_actions)" ]
  reads thermal=trapping
  tick_at 90
  [ "$(pm_actions)" = "$(printf 'pmset -a disablesleep 0\npmset sleepnow')" ]
  grep -q 'OFF (thermal-critical): thermal pressure Trapping' "$LIDGUARD_LOG"
}

@test "Heavy thermal pressure switches off after 60 s, not before" {
  arm_now 7200
  reads thermal=heavy
  tick_at 30
  [ "$(sleep_disabled)" = 1 ]
  tick_at 60
  [ "$(sleep_disabled)" = 1 ]
  tick_at 90
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'OFF (thermal-heavy): thermal pressure Heavy for 60 s' "$LIDGUARD_LOG"
}

@test "Heavy that eases before the window resets it" {
  arm_now 7200
  reads thermal=heavy
  tick_at 30
  reads thermal=moderate
  tick_at 60
  reads thermal=heavy
  tick_at 90
  tick_at 120
  [ "$(sleep_disabled)" = 1 ]
  tick_at 150
  [ "$(sleep_disabled)" = 0 ]
}

@test "Moderate thermal pressure never switches off" {
  arm_now 7200
  reads thermal=moderate
  for t in 30 60 90 120 150 180 600; do tick_at "$t"; done
  [ "$(sleep_disabled)" = 1 ]
}

@test "Sleeping thermal pressure switches off at once" {
  arm_now 7200
  reads thermal=sleeping
  tick_at 30
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'OFF (thermal-critical): thermal pressure Sleeping' "$LIDGUARD_LOG"
}

@test "a hot battery (46 C) switches off at once, on mains too" {
  arm_now 7200
  reads battery=46c
  tick_at 30
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'OFF (battery-hot): battery at 46.00 C (limit 45 C)' "$LIDGUARD_LOG"
}

@test "the hot limit is inclusive: 45.00 C trips, 44.99 C does not" {
  arm_now 7200
  reads battery=44.99c
  tick_at 30
  [ "$(sleep_disabled)" = 1 ]
  reads battery=45c
  tick_at 60
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'battery-hot' "$LIDGUARD_LOG"
}

@test "a warm battery (43 C) switches off after 90 s" {
  arm_now 7200
  reads battery=43c
  tick_at 30
  tick_at 90
  [ "$(sleep_disabled)" = 1 ]
  tick_at 119
  [ "$(sleep_disabled)" = 1 ]
  tick_at 120
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'OFF (battery-warm): battery at or over 42 C for 90 s' "$LIDGUARD_LOG"
}

@test "a warm battery that cools below the mark resets the window" {
  arm_now 7200
  reads battery=43c
  tick_at 30
  tick_at 60
  reads battery=41c
  tick_at 90
  reads battery=42c
  tick_at 120
  tick_at 180
  [ "$(sleep_disabled)" = 1 ]
  tick_at 210
  [ "$(sleep_disabled)" = 0 ]
}

@test "15% charge on battery switches off" {
  reads batt=battery
  arm_now 7200
  reads batt=battery-15
  tick_at 30
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'OFF (battery-low): charge at 15% on battery (floor 15%)' "$LIDGUARD_LOG"
}

@test "16% on battery holds, and 15% on mains holds" {
  reads batt=battery-16
  arm_now 7200
  tick_at 30
  [ "$(sleep_disabled)" = 1 ]
  reads batt=mains-15
  tick_at 60
  [ "$(sleep_disabled)" = 1 ]
}

@test "lid closed on battery warming 6 C in 9 minutes (a bag) switches off and sleeps" {
  reads batt=battery
  arm_now 7200
  reads lid=closed
  tick_at 30
  [ "$(pm_actions)" = "pmset displaysleepnow" ]
  clear_actions
  reads battery=36c
  tick_at 570
  [ "$(pm_actions)" = "$(printf 'pmset -a disablesleep 0\npmset sleepnow')" ]
  grep -q 'OFF (lid-warming): lid closed on battery and the battery warmed 6.00 C in 9 min' "$LIDGUARD_LOG"
}

@test "lid warming counts from the lowest reading inside the window" {
  reads batt=battery battery=35.5c
  arm_now 7200
  reads lid=closed
  tick_at 30
  reads battery=30c
  tick_at 60
  reads battery=34c
  tick_at 90
  [ "$(sleep_disabled)" = 1 ]
  reads battery=35c
  tick_at 120
  [ "$(sleep_disabled)" = 0 ]
}

@test "lid warming slower than the window does not switch off" {
  reads batt=battery
  arm_now 7200
  reads lid=closed
  tick_at 30
  reads battery=36c
  tick_at 700
  [ "$(sleep_disabled)" = 1 ]
}

@test "lid warming on mains does not count" {
  arm_now 7200
  reads lid=closed
  tick_at 30
  reads battery=36c
  tick_at 300
  [ "$(sleep_disabled)" = 1 ]
  [ ! -f "$LIDGUARD_STATE_DIR/lid-temps" ]
}

@test "opening the lid clears the warming samples" {
  reads batt=battery
  arm_now 7200
  reads lid=closed
  tick_at 30
  reads lid=open
  tick_at 60
  [ ! -f "$LIDGUARD_STATE_DIR/lid-temps" ]
  reads lid=closed battery=36c
  tick_at 90
  [ "$(sleep_disabled)" = 1 ]
}

@test "the display goes off once per closure, again after the lid reopens" {
  arm_now 7200
  reads lid=closed
  tick_at 30
  tick_at 60
  reads lid=open
  tick_at 90
  reads lid=closed
  tick_at 120
  [ "$(pm_actions)" = "$(printf 'pmset displaysleepnow\npmset displaysleepnow')" ]
}

@test "the first rule in order names the switch-off: Trapping before a hot battery" {
  arm_now 7200
  reads thermal=trapping battery=46c
  tick_at 30
  grep -q 'OFF (thermal-critical)' "$LIDGUARD_LOG"
  ! grep -q 'battery-hot' "$LIDGUARD_LOG"
}

@test "a danger rule outranks the timer on the same pass" {
  arm_now 60
  reads battery=46c
  tick_at 60
  grep -q 'OFF (battery-hot)' "$LIDGUARD_LOG"
}

@test "configured thresholds apply" {
  write_conf BATTERY_HOT_C=40 BATTERY_WARM_C=38
  arm_now 7200
  reads battery=41c
  tick_at 30
  grep -q 'OFF (battery-hot): battery at 41.00 C (limit 40 C)' "$LIDGUARD_LOG"
}

@test "THERMAL_HEAVY_SECONDS=0 switches off on the first Heavy pass" {
  write_conf THERMAL_HEAVY_SECONDS=0
  arm_now 7200
  reads thermal=heavy
  tick_at 30
  [ "$(sleep_disabled)" = 0 ]
}

@test "each armed pass logs its readings in one line" {
  arm_now 7200
  tick_at 30
  grep -q 'pass: thermal=Nominal (powermetrics) battery=30.00 C charge=85% power=mains lid=open sleep-disabled=1 mode=timed until' "$LIDGUARD_LOG"
}

@test "an indefinite mode holds through many passes in the same boot" {
  arm_now indefinite
  for t in 30 60 3600 43200 86400; do tick_at "$t"; done
  [ "$(sleep_disabled)" = 1 ]
  [ "$(state_value mode)" = indefinite ]
}
