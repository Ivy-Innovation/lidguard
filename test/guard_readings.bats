#!/usr/bin/env bats
# What the guard reads from the real output captured on a MacBook Pro and from hand-made variants: Apple silicon and
# Intel thermal readings, desktops without a battery, odd power sources.

load helper

setup() {
  setup_sandbox
}

readings() {
  run "$GUARD" readings
  [ "$status" -eq 0 ]
}

@test "real captured output: every reading parses" {
  reads thermal=nominal batt=real battery=real lid=real pm=real
  readings
  [ "${lines[0]}" = "thermal=Nominal (powermetrics) battery=31.03 C charge=28% power=mains lid=open sleep-disabled=0" ]
  [ "${lines[1]}" = "laptop=1 missing=none" ]
}

@test "each powermetrics level is read" {
  for level in nominal:Nominal moderate:Moderate heavy:Heavy trapping:Trapping sleeping:Sleeping; do
    reads "thermal=${level%%:*}"
    readings
    [[ "${lines[0]}" == "thermal=${level#*:} (powermetrics)"* ]]
  done
}

@test "Apple silicon never falls back to pmset -g therm" {
  reads thermal=none therm=intel-nominal
  readings
  [[ "${lines[0]}" == "thermal=? "* ]]
  [ "${lines[1]}" = "laptop=1 missing=thermal-pressure" ]
}

@test "Intel with no powermetrics pressure level: pmset -g therm stands in" {
  rm -f "$FAKE_DIR/arm64"
  reads thermal=none therm=real
  readings
  [[ "${lines[0]}" == "thermal=Nominal (therm)"* ]]
  reads thermal=garbled therm=intel-nominal
  readings
  [[ "${lines[0]}" == "thermal=Nominal (therm)"* ]]
}

@test "Intel: a speed limit under 100 is Moderate, at or under 50 is Heavy" {
  rm -f "$FAKE_DIR/arm64"
  reads thermal=none therm=intel-throttled
  readings
  [[ "${lines[0]}" == "thermal=Moderate (therm)"* ]]
  reads therm=intel-heavy
  readings
  [[ "${lines[0]}" == "thermal=Heavy (therm)"* ]]
  write_conf INTEL_SPEED_HEAVY_PCT=30
  readings
  [[ "${lines[0]}" == "thermal=Moderate (therm)"* ]]
}

@test "Intel: a thermal warning level of 5 or more is Trapping, 1 to 4 is Heavy" {
  rm -f "$FAKE_DIR/arm64"
  reads thermal=none therm=intel-warning
  readings
  [[ "${lines[0]}" == "thermal=Trapping (therm)"* ]]
  reads therm=intel-warning-low
  readings
  [[ "${lines[0]}" == "thermal=Heavy (therm)"* ]]
}

@test "Intel: powermetrics wins over pmset -g therm when it has a level" {
  rm -f "$FAKE_DIR/arm64"
  reads thermal=heavy therm=intel-nominal
  readings
  [[ "${lines[0]}" == "thermal=Heavy (powermetrics)"* ]]
}

@test "Intel: unrecognised pmset -g therm output is unreadable" {
  rm -f "$FAKE_DIR/arm64"
  reads thermal=none therm=garbled
  readings
  [[ "${lines[1]}" == *"thermal-pressure"* ]]
  reads therm=none
  readings
  [[ "${lines[1]}" == *"thermal-pressure"* ]]
}

@test "Intel switch-off end to end: a warning level trips thermal-critical" {
  rm -f "$FAKE_DIR/arm64"
  reads thermal=none therm=intel-nominal
  arm_now 3600
  reads therm=intel-warning
  at 30
  run "$GUARD" tick
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'OFF (thermal-critical): thermal pressure Trapping' "$LIDGUARD_LOG"
}

@test "a desktop with no battery: battery and lid readings are not needed" {
  reads batt=desktop battery=empty lid=empty
  readings
  [ "${lines[0]}" = "thermal=Nominal (powermetrics) battery=n/a charge=n/a power=mains lid=n/a sleep-disabled=0" ]
  [ "${lines[1]}" = "laptop=0 missing=none" ]
}

@test "a desktop arms, holds for hours and only thermal rules apply" {
  reads batt=desktop battery=empty lid=empty
  arm_now 7200
  local t
  for t in 30 60 90 120 3600; do
    at "$t"
    run "$GUARD" tick
  done
  [ "$(sleep_disabled)" = 1 ]
  grep -q 'battery=n/a charge=n/a power=mains lid=n/a' "$LIDGUARD_LOG"
  reads thermal=trapping
  at 3630
  run "$GUARD" tick
  [ "$(sleep_disabled)" = 0 ]
}

@test "a desktop on a UPS reads as on battery and still needs no charge" {
  reads batt=desktop-ups battery=empty lid=empty
  readings
  [[ "${lines[0]}" == *"power=battery"* ]]
  [ "${lines[1]}" = "laptop=0 missing=none" ]
}

@test "the battery temperature keeps hundredths" {
  reads battery=35.5c
  readings
  [[ "${lines[0]}" == *"battery=35.50 C"* ]]
}

@test "charge and source from pmset -g batt" {
  reads batt=battery-15
  readings
  [[ "${lines[0]}" == *"charge=15% power=battery"* ]]
}

@test "the lid reads closed" {
  reads lid=closed
  readings
  [[ "${lines[0]}" == *"lid=closed"* ]]
}

@test "readings changes nothing" {
  readings
  [ -z "$(pm_actions)" ]
}
