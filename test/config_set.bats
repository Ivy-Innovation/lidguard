#!/usr/bin/env bats
# Setting one key: the guard's `config-set KEY VALUE` and the CLI's `lidguard config [KEY VALUE]`. A missing config is
# created from the example's own text; an existing one keeps every other line; an unknown key, a value out of range, a
# warm mark at or over the hot one, or a config the guard would not trust leaves everything as it was; with passwordless
# on, the CLI goes through `sudo -n GUARD config-set`. Nothing here touches the real /etc.

load helper

setup() {
  setup_sandbox
  reads smc=auto
}

set_key() {
  run "$GUARD" config-set "$@"
}

value_of() {
  "$GUARD" config 2>/dev/null | sed -n "s/^$1=//p"
}

@test "no config: config-set writes the example's text with the one line changed, owned and mode 644" {
  [ ! -e "$LIDGUARD_CONF" ]
  set_key FAN_CONTROL 1
  [ "$status" -eq 0 ]
  [[ "$output" == "lidguard: FAN_CONTROL=1 in $LIDGUARD_CONF (was 0)" ]]
  [ -f "$LIDGUARD_CONF" ]
  diff <(sed 's/^FAN_CONTROL=0$/FAN_CONTROL=1/' "$REPO/etc/lidguard.conf.example") "$LIDGUARD_CONF"
  [ "$(stat -f %Lp "$LIDGUARD_CONF")" = 644 ]
  [ "$(stat -f %u "$LIDGUARD_CONF")" = "$LIDGUARD_TRUST_UID" ]
  [ "$(value_of FAN_CONTROL)" = 1 ]
  grep -q 'CONFIG FAN_CONTROL=1 (was 0)' "$LIDGUARD_LOG"
  # the written file parses with no notes
  run "$GUARD" config
  [[ "$output" != *"config:"* ]]
}

@test "the guard's template is the example, word for word" {
  set_key MAX_HOURS 12
  [ "$status" -eq 0 ]
  diff "$REPO/etc/lidguard.conf.example" "$LIDGUARD_CONF"
}

@test "an existing config keeps every other line; setting a value it already has changes nothing" {
  printf '# my settings\nFAN_CONTROL=1\n\n  BATTERY_LOW_PCT = 20\nMAX_HOURS=8\r\n' >"$LIDGUARD_CONF"
  chmod 644 "$LIDGUARD_CONF"
  cp "$LIDGUARD_CONF" "$BATS_TEST_TMPDIR/before"
  set_key FAN_CONTROL 1
  [ "$status" -eq 0 ]
  cmp "$BATS_TEST_TMPDIR/before" "$LIDGUARD_CONF"
  set_key BATTERY_LOW_PCT 25
  [ "$status" -eq 0 ]
  [ "$(cat "$LIDGUARD_CONF")" = "$(printf '# my settings\nFAN_CONTROL=1\n\nBATTERY_LOW_PCT=25\nMAX_HOURS=8\r')" ]
  set_key FAN_HOLD_MINUTES 45
  [ "$(tail -n 1 "$LIDGUARD_CONF")" = "FAN_HOLD_MINUTES=45" ]
  [ "$(value_of BATTERY_LOW_PCT)" = 25 ]
  [ "$(value_of MAX_HOURS)" = 8 ]
  [ "$(value_of FAN_HOLD_MINUTES)" = 45 ]
}

@test "a key given twice: the first line takes the value, the later ones go; a commented line stays" {
  write_conf '# FAN_CONTROL=1 is commented out' FAN_CONTROL=0 NOTIFY=1 FAN_CONTROL=0
  set_key FAN_CONTROL 1
  [ "$status" -eq 0 ]
  [ "$(cat "$LIDGUARD_CONF")" = "$(printf '# FAN_CONTROL=1 is commented out\nFAN_CONTROL=1\nNOTIFY=1')" ]
}

@test "refused, with nothing written: an unknown key, a value out of range, warm not below hot" {
  write_conf BATTERY_HOT_C=45
  cp "$LIDGUARD_CONF" "$BATS_TEST_TMPDIR/before"
  set_key FROBNICATE 1
  [ "$status" -eq 64 ]
  [[ "$output" == *"FROBNICATE is not a setting lidguard knows"* ]]
  set_key FAN_CONTROL 2
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAN_CONTROL must be 0 to 1 (the default is 0); nothing was changed"* ]]
  set_key BATTERY_WARM_C 45
  [ "$status" -eq 1 ]
  [[ "$output" == *"BATTERY_WARM_C (45) must stay below BATTERY_HOT_C (45)"* ]]
  set_key BATTERY_HOT_C 40
  [ "$status" -eq 1 ]
  cmp "$BATS_TEST_TMPDIR/before" "$LIDGUARD_CONF"
  [ -z "$(grep CONFIG "$LIDGUARD_LOG" 2>/dev/null || true)" ]
  [ -z "$(find "$(dirname "$LIDGUARD_CONF")" -name '*.lidguard-new.*')" ]
}

@test "refused: a config the guard would not trust is never written through" {
  printf 'FAN_CONTROL=0\n' >"$BATS_TEST_TMPDIR/elsewhere"
  ln -s "$BATS_TEST_TMPDIR/elsewhere" "$LIDGUARD_CONF"
  set_key FAN_CONTROL 1
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not a regular file; nothing was changed"* ]]
  [ "$(cat "$BATS_TEST_TMPDIR/elsewhere")" = FAN_CONTROL=0 ]
  rm "$LIDGUARD_CONF"
  write_conf FAN_CONTROL=0
  chmod 664 "$LIDGUARD_CONF"
  set_key FAN_CONTROL 1
  [ "$status" -eq 1 ]
  [[ "$output" == *"writable by group or others; nothing was changed"* ]]
  [ "$(cat "$LIDGUARD_CONF")" = FAN_CONTROL=0 ]
  chmod 644 "$LIDGUARD_CONF"
  LIDGUARD_TRUST_UID=0 run "$GUARD" config-set FAN_CONTROL 1
  [ "$status" -eq 1 ]
  [[ "$output" == *"is not owned by uid 0; nothing was changed"* ]]
}

@test "config-set takes exactly a key of capitals and a whole number" {
  for args in "" "FAN_CONTROL" "fan_control 1" "FAN_CONTROL one" "FAN_CONTROL 123456" "FAN_CONTROL 1 2" "FAN-CONTROL 1"; do
    # shellcheck disable=SC2086
    run "$GUARD" config-set $args
    [ "$status" -eq 64 ] || { echo "accepted: '$args'" >&2; return 1; }
  done
  [ ! -e "$LIDGUARD_CONF" ]
}

@test "config-set runs as root only" {
  unset LIDGUARD_ALLOW_NONROOT
  set_key FAN_CONTROL 1
  [ "$status" -eq 64 ]
  [[ "$output" == *"config-set runs as root"* ]]
  [ ! -e "$LIDGUARD_CONF" ]
}

@test "FAN_CONTROL set to 0 gives held fans back at once" {
  write_conf FAN_CONTROL=1
  run "$GUARD" fan 2000
  [ "$status" -eq 0 ]
  [ -f "$LIDGUARD_STATE_DIR/fan" ]
  clear_actions
  set_key FAN_CONTROL 0
  [ "$status" -eq 0 ]
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  [ ! -f "$LIDGUARD_STATE_DIR/fan" ]
}

@test "lidguard config lists the settings in force; lidguard config KEY VALUE sets one through the guard" {
  run "$CLI" install
  [ "$status" -eq 0 ]
  run "$CLI" config
  [ "$status" -eq 0 ]
  [[ "$output" == *"FAN_CONTROL=0"* ]]
  [[ "$output" == *"MAX_HOURS=12"* ]]
  run "$CLI" config FAN_CONTROL 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"FAN_CONTROL=1 in $LIDGUARD_CONF (was 0)"* ]]
  run "$CLI" fan
  [[ "$output" == *"control: on"* ]]
}

@test "lidguard config refuses a malformed key or value before any root call" {
  run "$CLI" install
  clear_actions
  for args in "fan_control 1" "FAN_CONTROL x" "FAN_CONTROL 123456" "FAN_CONTROL"; do
    # shellcheck disable=SC2086
    run "$CLI" config $args
    [ "$status" -eq 64 ] || { echo "accepted: '$args'" >&2; return 1; }
  done
  [ ! -e "$FAKE_DIR/sudo-calls" ]
  [ ! -e "$LIDGUARD_CONF" ]
}

@test "with passwordless on, lidguard config goes through sudo -n GUARD config-set" {
  run "$CLI" install
  run "$CLI" passwordless on
  [ "$status" -eq 0 ]
  clear_actions
  run "$CLI" config FAN_CONTROL 1
  [ "$status" -eq 0 ]
  grep -q "^sudo -n $LIDGUARD_GUARD config-set FAN_CONTROL 1$" "$FAKE_DIR/sudo-calls"
  [ -z "$(grep -v -E "^sudo -n (-k )?$LIDGUARD_GUARD " "$FAKE_DIR/sudo-calls" || true)" ]
}
