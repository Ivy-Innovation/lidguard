#!/usr/bin/env bats
# Fans: the guard's `fan` subcommand and every way a hold ends (expiry, any switch-off, a trip, heat, unreadable fans or
# thermal pressure, the loop's start, uninstall), against the fake helper; `lidguard fan`; and the real helper's own
# argument checks, plus one read-only read of this Mac's SMC. Nothing here writes a real fan.

load helper
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  reads smc=auto
}

fan_on() {
  write_conf FAN_CONTROL=1 "$@"
}

hold() {
  run "$GUARD" fan "$1"
  [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }
}

pass() {
  at "$1"
  run "$GUARD" tick
}

held() {
  [ -f "$LIDGUARD_STATE_DIR/fan" ]
}

not_held() {
  [ ! -f "$LIDGUARD_STATE_DIR/fan" ]
}

@test "fan control is off by default: a hold is refused and nothing is written" {
  run "$GUARD" fan 3000
  [ "$status" -eq 2 ]
  [[ "$output" == *"fan control is off; read the README"*"lidguard config FAN_CONTROL 1"* ]]
  [ -z "$(smc_sets)" ]
  not_held
  grep -q 'REFUSED fan: fan control is off' "$LIDGUARD_LOG"
}

@test "a hold sets every fan, clamped to its own range, and records the hold and its end" {
  fan_on
  hold 3000
  [ "$(smc_sets)" = "$(printf 'smc set 0 3000\nsmc set 1 3000')" ]
  [ "$(sed -n 's/^until=//p' "$LIDGUARD_STATE_DIR/fan")" = $((T0 + 1800)) ]
  [[ "$output" == "fans: fan 0 at 3000 rpm, fan 1 at 3000 rpm until "* ]]
  clear_actions
  hold 99999
  [ "$(smc_sets)" = "$(printf 'smc set 0 5348\nsmc set 1 5776')" ]
  clear_actions
  hold 0
  [ "$(smc_sets)" = "$(printf 'smc set 0 1499\nsmc set 1 1499')" ]
  grep -q '"kind":"fan","mode":"manual","rpm":0,' "$LIDGUARD_STATE_DIR/history.jsonl"
}

@test "FAN_HOLD_MINUTES sets the hold; asking again renews it" {
  fan_on FAN_HOLD_MINUTES=5
  hold 2000
  [ "$(sed -n 's/^until=//p' "$LIDGUARD_STATE_DIR/fan")" = $((T0 + 300)) ]
  at 200
  hold 2500
  [ "$(sed -n 's/^until=//p' "$LIDGUARD_STATE_DIR/fan")" = $((T0 + 500)) ]
}

@test "the hold ends when its time is up" {
  fan_on FAN_HOLD_MINUTES=5
  hold 2000
  clear_actions
  pass 299
  [ -z "$(smc_sets)" ]
  held
  pass 300
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  not_held
  grep -q 'FAN auto (expired)' "$LIDGUARD_LOG"
  grep -q '"kind":"fan","mode":"auto","reason":"expired","ok":true' "$LIDGUARD_STATE_DIR/history.jsonl"
}

@test "the hold ends when lidguard switches off: asked, a trip, the timer" {
  fan_on
  arm_now 3600
  hold 2000
  clear_actions
  at 10
  run "$GUARD" disarm
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  grep -q 'FAN auto (off)' "$LIDGUARD_LOG"

  arm_now 3600
  hold 2000
  clear_actions
  reads battery=46c
  pass 30
  [[ "$(pm_actions)" == *"disablesleep 0"* ]]
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  reads battery=30c

  at 40
  arm_now 60
  hold 2000
  clear_actions
  pass 100
  grep -q 'OFF (timer)' "$LIDGUARD_LOG"
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
}

@test "lidguard off with no hold writes no fan" {
  arm_now 3600
  at 10
  run "$GUARD" disarm
  [ -z "$(smc_sets)" ]
}

@test "heat ends the hold: thermal pressure Heavy or worse, or the battery at the warm mark" {
  fan_on
  hold 2000
  clear_actions
  reads notify=2
  pass 30
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  grep -q 'FAN auto (heat)' "$LIDGUARD_LOG"
  reads notify=0
  hold 2000
  clear_actions
  reads battery=42c
  pass 60
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
}

@test "a hold is refused while the Mac is hot" {
  fan_on
  reads notify=2
  run "$GUARD" fan 4000
  [ "$status" -eq 2 ]
  [[ "$output" == *"thermal pressure is Heavy; the Mac's own fan control stays in charge"* ]]
  reads notify=0 battery=43c
  run "$GUARD" fan 4000
  [ "$status" -eq 2 ]
  [[ "$output" == *"the battery is at 43.00 C (warm mark 42 C)"* ]]
  [ -z "$(smc_sets)" ]
}

@test "unreadable fans or thermal pressure end the hold; a failed release is retried until the SMC takes it" {
  fan_on
  hold 2000
  clear_actions
  reads notify=none
  pass 30
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  not_held
  reads notify=0
  hold 2000
  clear_actions
  # the helper stops answering: the release fails, stays owed, and is logged once
  touch "$FAKE_DIR/smc-fail-set"
  rm -f "$FAKE_DIR/smc.json"
  pass 60
  held
  grep -q '^pending=unread$' "$LIDGUARD_STATE_DIR/fan"
  pass 90
  [ "$(grep -c 'ERROR: could not give the fans back' "$LIDGUARD_LOG")" -eq 1 ]
  [[ "$(notification_text)" == *"could not give the fans back to automatic"* ]]
  grep -q '"kind":"fan","mode":"auto","reason":"unread","ok":false' "$LIDGUARD_STATE_DIR/history.jsonl"
  # it answers again with the fans still manual: the owed release goes through, readings or not
  rm -f "$FAKE_DIR/smc-fail-set"
  reads smc=real
  clear_actions
  pass 120
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  not_held
}

@test "a laptop's unreadable battery temperature ends the hold" {
  fan_on
  hold 2000
  clear_actions
  reads battery=none
  pass 30
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
}

@test "FAN_CONTROL set back to 0 ends the hold" {
  fan_on
  hold 2000
  clear_actions
  write_conf FAN_CONTROL=0
  pass 30
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  grep -q '"reason":"disabled"' "$LIDGUARD_STATE_DIR/history.jsonl"
}

@test "fans found automatic again without lidguard: the hold is dropped without a write" {
  fan_on
  hold 2000
  reads smc=auto
  clear_actions
  pass 30
  [ -z "$(smc_sets)" ]
  not_held
  grep -q '"reason":"outside","ok":true' "$LIDGUARD_STATE_DIR/history.jsonl"
}

@test "fans another tool holds manual are left alone: lidguard never writes without a hold of its own" {
  fan_on
  reads smc=real
  local i
  for i in 0 1 2 3; do pass $((i * 30)); done
  arm_now 3600
  pass 150
  at 160
  run "$GUARD" disarm
  [ -z "$(smc_sets)" ]
}

@test "the loop's start gives back a hold left from before (a restart); without one it writes nothing" {
  export LIDGUARD_LOOP_MAX=1
  run "$GUARD" loop
  [ -z "$(smc_sets)" ]
  fan_on
  hold 2000
  clear_actions
  run "$GUARD" loop
  [ "$status" -eq 0 ]
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  grep -q 'FAN auto (boot)' "$LIDGUARD_LOG"
}

@test "uninstall gives the fans back and removes the helper beside the guard" {
  run "$CLI" install
  [ "$status" -eq 0 ]
  [ -x "$LIDGUARD_SMC" ]
  fan_on
  run "$CLI" fan 2000
  [ "$status" -eq 0 ]
  clear_actions
  run "$CLI" uninstall
  [ "$status" -eq 0 ]
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  [ ! -e "$LIDGUARD_SMC" ]
  [ ! -e "$LIDGUARD_GUARD" ]
}

@test "a set that fails half way returns every fan to automatic and exits 1" {
  fan_on
  # fan 1's write fails: the fake fails every set, so fan 0's does too, and the release is attempted
  touch "$FAKE_DIR/smc-fail-set"
  run "$GUARD" fan 2000
  [ "$status" -eq 1 ]
  [[ "$output" == *"the SMC did not take 2000 rpm for fan 0; giving every fan back to automatic"* ]]
  [[ "$(smc_sets)" == "smc set 0 2000"* ]]
  # the release failed too, so it is owed
  grep -q '^pending=unread$' "$LIDGUARD_STATE_DIR/fan"
}

@test "refused: no fans, unsupported, unreadable, or a helper that is not root's alone" {
  fan_on
  reads smc=nofans
  run "$GUARD" fan 2000
  [ "$status" -eq 2 ]
  [[ "$output" == *"this Mac reports no fans"* ]]
  reads smc=unsupported
  run "$GUARD" fan 2000
  [ "$status" -eq 2 ]
  [[ "$output" == *"unsupported on this Mac"* ]]
  reads smc=garbled
  run "$GUARD" fan 2000
  [ "$status" -eq 2 ]
  [[ "$output" == *"the fans could not be read"* ]]
  reads smc=auto
  chmod 775 "$LIDGUARD_SMC"
  rm -f "$FAKE_DIR/smc-calls"
  run "$GUARD" fan 2000
  [ "$status" -eq 2 ]
  [[ "$output" == *"the fan helper cannot be used: $LIDGUARD_SMC is writable by group or others"* ]]
  # an untrusted helper is never run, not even to read
  [ ! -f "$FAKE_DIR/smc-calls" ]
  chmod 755 "$LIDGUARD_SMC"
  ln -sf "$FAKES/lidguard-smc" "$SB/smc-link"
  export LIDGUARD_SMC="$SB/smc-link"
  run "$GUARD" fan 2000
  [ "$status" -eq 2 ]
  [[ "$output" == *"is not a regular file"* ]]
  [ -z "$(smc_sets)" ]
}

@test "an untrusted helper is not run by the passes either" {
  chmod 777 "$LIDGUARD_SMC"
  pass 0
  [ ! -f "$FAKE_DIR/smc-calls" ]
  [[ "$(history_lines)" == *'"fan_rpm":null'* ]]
}

@test "the guard's fan argument: auto or at most five digits, nothing else" {
  fan_on
  local a
  for a in "" abc -1 3000rpm 123456 "1 2" "\$(id)" 30.5; do
    run "$GUARD" fan "$a"
    [ "$status" -eq 64 ]
  done
  run "$GUARD" fan
  [ "$status" -eq 64 ]
  run "$GUARD" fan 1 2
  [ "$status" -eq 64 ]
  [ -z "$(smc_sets)" ]
}

@test "fan auto with no hold changes nothing; with a hold gives the fans back" {
  run "$GUARD" fan auto
  [ "$status" -eq 0 ]
  [[ "$output" == *"lidguard holds no fan; nothing changed"* ]]
  [ -z "$(smc_sets)" ]
  fan_on
  hold 2000
  clear_actions
  run "$GUARD" fan auto
  [ "$status" -eq 0 ]
  [ "$(smc_sets)" = "$(printf 'smc set 0 auto\nsmc set 1 auto')" ]
  grep -q '"reason":"asked","ok":true' "$LIDGUARD_STATE_DIR/history.jsonl"
}

@test "an Intel Mac with one fan in fpe2 is handled the same way" {
  fan_on
  reads smc=intel
  hold 1000
  [ "$(smc_sets)" = "smc set 0 2160" ]
}

@test "lidguard fan shows the fans, whose hold it is, and whether control is on" {
  run "$CLI" install
  run "$CLI" fan
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "fan 0: 1503 rpm (range 1499 to 5348, target 1500), auto" ]]
  [[ "$output" == *"control: off (read the README"*"lidguard config FAN_CONTROL 1)"* ]]
  reads smc=real
  run "$CLI" fan
  [[ "$output" == *"manual, but not lidguard's doing"* ]]
  reads smc=auto
  fan_on
  run "$CLI" fan 2500
  [ "$status" -eq 0 ]
  run "$CLI" fan
  [[ "$output" == *"held by lidguard at 2500 rpm until"* ]]
  [[ "$output" == *"control: on"* ]]
  reads smc=unsupported
  run "$CLI" fan
  [[ "$output" == *"control: unsupported on this Mac"* ]]
}

@test "lidguard fan RPM and auto go through the guard as root, with sudo -n when passwordless" {
  run "$CLI" install
  run "$CLI" passwordless on
  fan_on
  clear_actions
  run "$CLI" fan 2500
  [ "$status" -eq 0 ]
  grep -q "^sudo -n $LIDGUARD_GUARD fan 2500$" "$FAKE_DIR/sudo-calls"
  run "$CLI" fan auto
  [ "$status" -eq 0 ]
  grep -q "^sudo -n $LIDGUARD_GUARD fan auto$" "$FAKE_DIR/sudo-calls"
  # the guard's refusal comes back as the CLI's exit
  write_conf FAN_CONTROL=0
  run "$CLI" fan 2500
  [ "$status" -eq 2 ]
}

@test "lidguard fan checks its argument before anything runs" {
  run "$CLI" install
  clear_actions
  local a
  for a in abc 123456 -5 "2 5"; do
    run "$CLI" fan "$a"
    [ "$status" -eq 64 ]
  done
  run "$CLI" fan 1 2
  [ "$status" -eq 64 ]
  [ ! -f "$FAKE_DIR/sudo-calls" ]
}

@test "the passes record each fan's speed in the history" {
  reads smc=real
  pass 0
  [[ "$(history_lines)" == *'"fan_rpm":[4461,4433]'* ]]
  reads smc=none
  pass 30
  [[ "$(tail -n 1 "$LIDGUARD_STATE_DIR/history.jsonl")" == *'"fan_rpm":null'* ]]
}

# ------------------------------------------------------------------------------------------- the real helper

@test "the real helper: usage, strict arguments, and set refused as a normal user before it touches the SMC" {
  local smc="$REPO/libexec/lidguard-smc"
  [ -x "$smc" ] || skip "the helper is not built (make smc)"
  [ "$(id -u)" != 0 ] || skip "runs as a normal user only"
  run "$smc"
  [ "$status" -eq 64 ]
  run "$smc" version
  [ "$output" = "lidguard-smc 0.3.1" ]
  run "$smc" set 0 auto
  [ "$status" -eq 2 ]
  [[ "$output" == *"setting a fan needs root"* ]]
  run "$smc" set 0 3000
  [ "$status" -eq 2 ]
  local a
  for a in "x auto" "0 fast" "0 123456" "10 auto" "0 -1" "0 3000 extra" "0"; do
    # shellcheck disable=SC2086
    run "$smc" set $a
    [ "$status" -eq 64 ]
  done
  run "$smc" read extra
  [ "$status" -eq 64 ]
}

@test "the real helper reads this Mac's SMC (read-only): a lidguard-smc/1 answer, or unsupported (exit 3)" {
  local smc="$REPO/libexec/lidguard-smc"
  [ -x "$smc" ] || skip "the helper is not built (make smc)"
  run --separate-stderr "$smc" read
  [ "$status" -eq 0 ] || [ "$status" -eq 3 ]
  [[ "${lines[0]}" == '{"schema":"lidguard-smc/1","arch":"'* ]]
  if [ "$status" -eq 0 ]; then
    [[ "${lines[0]}" =~ \"count\":[0-8], ]]
  fi
}

@test "a Mac with no fans, or a helper that answers garbage: every pass still runs and the rules still trip" {
  local smc
  for smc in nofans garbled; do
    setup_sandbox
    reads smc="$smc"
    pass 0
    [ "$status" -eq 0 ]
    arm_now 3600
    pass 30
    [ "$status" -eq 0 ]
    reads battery=46c
    pass 60
    grep -q 'OFF (battery-hot)' "$LIDGUARD_LOG"
    [ "$(sleep_disabled)" = 0 ]
  done
  printf 'echo "{\\"schema\\":\\"lidguard-smc/1\\",\\"count\\":2,"; printf "\\\\377\\\\000\\n"; exit 0\n' >"$LIDGUARD_SMC"
  chmod 755 "$LIDGUARD_SMC"
  reads battery=30c
  arm_now 3600
  pass 90
  [ "$status" -eq 0 ]
  local before
  before=$(grep -c 'OFF (battery-hot)' "$LIDGUARD_LOG")
  reads battery=46c
  pass 120
  [ "$(grep -c 'OFF (battery-hot)' "$LIDGUARD_LOG")" -eq $((before + 1)) ]
}
