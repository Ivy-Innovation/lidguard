#!/usr/bin/env bats
# /etc/lidguard.conf: parsed, never sourced; each value a whole number inside its bounds or the default stands, with a
# log line once per change.

load helper

setup() {
  setup_sandbox
}

config() {
  run "$GUARD" config
}

value_of() {
  printf '%s\n' "$output" | sed -n "s/^$1=//p"
}

@test "no config file: every default" {
  config
  [ "$status" -eq 0 ]
  [ "$(value_of MAX_HOURS)" = 12 ]
  [ "$(value_of THERMAL_HEAVY_SECONDS)" = 60 ]
  [ "$(value_of BATTERY_HOT_C)" = 45 ]
  [ "$(value_of BATTERY_WARM_C)" = 42 ]
  [ "$(value_of BATTERY_WARM_SECONDS)" = 90 ]
  [ "$(value_of BATTERY_LOW_PCT)" = 15 ]
  [ "$(value_of LID_RISE_C)" = 5 ]
  [ "$(value_of LID_RISE_SECONDS)" = 600 ]
  [ "$(value_of UNREAD_SECONDS)" = 60 ]
  [ "$(value_of INTEL_SPEED_HEAVY_PCT)" = 50 ]
  [ "$(value_of REQUIRE_IMMEDIATE_LOCK)" = 1 ]
  [ "$(value_of NOTIFY)" = 1 ]
}

@test "valid values are read, with comments, blank lines, spaces and CRLF endings" {
  printf '# lidguard\n\nBATTERY_HOT_C=44\n  BATTERY_LOW_PCT = 20  \nMAX_HOURS=8\r\nNOTIFY=0\n' >"$LIDGUARD_CONF"
  chmod 644 "$LIDGUARD_CONF"
  config
  [ "$(value_of BATTERY_HOT_C)" = 44 ]
  [ "$(value_of BATTERY_LOW_PCT)" = 20 ]
  [ "$(value_of MAX_HOURS)" = 8 ]
  [ "$(value_of NOTIFY)" = 0 ]
  [[ "$output" != *"config:"* ]]
}

@test "a last line without a newline is read" {
  printf 'MAX_HOURS=3' >"$LIDGUARD_CONF"
  chmod 644 "$LIDGUARD_CONF"
  config
  [ "$(value_of MAX_HOURS)" = 3 ]
}

@test "non-integers are rejected and the default stands, with a note" {
  write_conf 'BATTERY_HOT_C=44.5' 'MAX_HOURS=eight' 'BATTERY_LOW_PCT=-5' 'LID_RISE_C=' 'UNREAD_SECONDS="90"'
  config
  [ "$(value_of BATTERY_HOT_C)" = 45 ]
  [ "$(value_of MAX_HOURS)" = 12 ]
  [ "$(value_of BATTERY_LOW_PCT)" = 15 ]
  [ "$(value_of LID_RISE_C)" = 5 ]
  [ "$(value_of UNREAD_SECONDS)" = 60 ]
  [[ "$output" == *"line 1: BATTERY_HOT_C is not a whole number; the default 45 is used"* ]]
  [[ "$output" == *"line 2: MAX_HOURS is not a whole number"* ]]
}

@test "values outside their bounds are rejected" {
  write_conf BATTERY_HOT_C=60 MAX_HOURS=0 UNREAD_SECONDS=10 BATTERY_LOW_PCT=4 NOTIFY=2
  config
  [ "$(value_of BATTERY_HOT_C)" = 45 ]
  [ "$(value_of MAX_HOURS)" = 12 ]
  [ "$(value_of UNREAD_SECONDS)" = 60 ]
  [ "$(value_of BATTERY_LOW_PCT)" = 15 ]
  [ "$(value_of NOTIFY)" = 1 ]
  [[ "$output" == *"BATTERY_HOT_C 60 is outside 35 to 50"* ]]
}

@test "leading zeros are read as decimal" {
  write_conf BATTERY_HOT_C=044 MAX_HOURS=09
  config
  [ "$(value_of BATTERY_HOT_C)" = 44 ]
  [ "$(value_of MAX_HOURS)" = 9 ]
}

@test "a huge number is rejected, not overflowed" {
  write_conf MAX_HOURS=99999999999999999999
  config
  [ "$(value_of MAX_HOURS)" = 12 ]
}

@test "unknown keys and lines without = are noted and ignored" {
  write_conf 'SOMETHING=1' 'just words' 'max_hours=2'
  config
  [ "$(value_of MAX_HOURS)" = 12 ]
  [[ "$output" == *"line 1: unknown key; ignored"* ]]
  [[ "$output" == *"line 2 is not KEY=value; ignored"* ]]
}

@test "a warm mark at or over the hot limit restores both defaults" {
  write_conf BATTERY_HOT_C=40 BATTERY_WARM_C=40
  config
  [ "$(value_of BATTERY_HOT_C)" = 45 ]
  [ "$(value_of BATTERY_WARM_C)" = 42 ]
  [[ "$output" == *"BATTERY_WARM_C is not below BATTERY_HOT_C"* ]]
}

@test "the file is never executed" {
  local marker="$BATS_TEST_TMPDIR/pwned"
  write_conf "MAX_HOURS=\$(touch $marker)" "\`touch $marker\`" "touch $marker" "NOTIFY=1; touch $marker"
  config
  [ "$(value_of MAX_HOURS)" = 12 ]
  run "$GUARD" tick
  [ ! -e "$marker" ]
}

@test "a config writable by group or others is ignored whole" {
  write_conf BATTERY_HOT_C=44
  chmod 664 "$LIDGUARD_CONF"
  config
  [ "$(value_of BATTERY_HOT_C)" = 45 ]
  [[ "$output" == *"writable by group or others; the defaults are used"* ]]
  chmod 646 "$LIDGUARD_CONF"
  config
  [ "$(value_of BATTERY_HOT_C)" = 45 ]
}

@test "a config not owned by the trusted uid (root) is ignored whole" {
  write_conf BATTERY_HOT_C=44
  LIDGUARD_TRUST_UID=0 run "$GUARD" config
  [ "$(value_of BATTERY_HOT_C)" = 45 ]
  [[ "$output" == *"is not owned by uid 0"* ]]
}

@test "a config that is a symlink is ignored" {
  local real="$BATS_TEST_TMPDIR/real.conf"
  printf 'BATTERY_HOT_C=44\n' >"$real"
  ln -s "$real" "$LIDGUARD_CONF"
  config
  [ "$(value_of BATTERY_HOT_C)" = 45 ]
  [[ "$output" == *"is not a regular file"* ]]
}

@test "config notes are logged once, not on every pass" {
  write_conf BATTERY_HOT_C=nope
  reads pm=sleep-disabled
  run "$GUARD" tick
  run "$GUARD" tick
  run "$GUARD" tick
  [ "$(grep -c 'BATTERY_HOT_C is not a whole number' "$LIDGUARD_LOG")" -eq 1 ]
  write_conf BATTERY_HOT_C=99
  run "$GUARD" tick
  run "$GUARD" tick
  [ "$(grep -c 'BATTERY_HOT_C 99 is outside 35 to 50' "$LIDGUARD_LOG")" -eq 1 ]
  write_conf BATTERY_HOT_C=44
  run "$GUARD" tick
  [ ! -f "$LIDGUARD_STATE_DIR/config-notes" ]
}

@test "tools earlier in PATH (a GNU stat, say) are not used" {
  local bad="$BATS_TEST_TMPDIR/badbin"
  mkdir -p "$bad"
  for tool in stat sed awk date; do
    printf '#!/bin/sh\necho "wrong %s" >&2\nexit 9\n' "$tool" >"$bad/$tool"
    chmod +x "$bad/$tool"
  done
  write_conf BATTERY_HOT_C=44
  PATH="$bad:$PATH" run "$GUARD" config
  [ "$status" -eq 0 ]
  [ "$(value_of BATTERY_HOT_C)" = 44 ]
  PATH="$bad:$PATH" run "$CLI" status
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "off: closing the lid sleeps the Mac" ]]
}
