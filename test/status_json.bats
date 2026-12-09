#!/usr/bin/env bats
# lidguard status --json: the lidguard-status/1 document in each state, validated against docs/schema, plus its exit
# codes. And the examples in docs/examples, which the app is built against.

load helper
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
}

install_it() {
  run "$CLI" install
  [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }
  clear_actions
}

# status_doc: run status --json, keep the document in $SB/s.json, and validate it.
status_doc() {
  run --separate-stderr "$CLI" status --json
  printf '%s\n' "$output" >"$SB/s.json"
  validate lidguard-status "$SB/s.json"
}

# field PATH: one value from the document, as JSON (python3, as install.bats uses).
field() {
  /usr/bin/python3 -c 'import json, sys
v = json.load(open(sys.argv[1]))
for k in sys.argv[2].split("."):
    v = v[int(k)] if isinstance(v, list) else v[k]
print(json.dumps(v))' "$SB/s.json" "$1"
}

@test "the examples in docs/examples are valid, and a document with an unknown field is not" {
  local f
  for f in "$REPO"/docs/examples/status-*.json; do validate lidguard-status "$f"; done
  for f in "$REPO"/docs/examples/history-*.json; do validate lidguard-history "$f"; done
  sed 's/"on": true,/"on": true, "extra": 1,/' "$REPO/docs/examples/status-on-timed.json" >"$SB/bad.json"
  run validate lidguard-status "$SB/bad.json"
  [ "$status" -ne 0 ]
}

@test "not installed: a valid document, exit 2, no-data readings" {
  status_doc
  [ "$status" -eq 2 ]
  [ "$(field guard.installed)" = false ]
  [ "$(field guard.health)" = '"not-installed"' ]
  [ "$(field readings.thermal_pressure.status)" = '"no-data"' ]
  [ "$(field on)" = false ]
  [ "$(field schema)" = '"lidguard-status/1"' ]
  [ "$(field version)" = '"0.2.1"' ]
  [ "$(field os.version)" = '"26.5.2"' ]
}

@test "installed and off, after a pass: health ok, readings from the cheap source, fresh" {
  install_it
  reads smc=auto
  "$GUARD" tick
  at 12
  status_doc
  [ "$status" -eq 0 ]
  [ "$(field guard.installed)" = true ]
  [ "$(field guard.health)" = '"ok"' ]
  [ "$(field guard.loop)" = '"running"' ]
  [ "$(field guard.pid)" = 4242 ]
  [ "$(field guard.version)" = '"0.2.1"' ]
  [ "$(field guard.heartbeat)" = "\"$(date -u -r "$T0" '+%Y-%m-%dT%H:%M:%SZ')\"" ]
  [ "$(field guard.heartbeat_age_s)" = 12 ]
  [ "$(field readings.age_s)" = 12 ]
  [ "$(field readings.thermal_pressure)" = '{"value": "Nominal", "status": "ok", "source": "notify"}' ]
  [ "$(field readings.battery_temperature)" = '{"value": 30.0, "unit": "C", "status": "ok"}' ]
  [ "$(field readings.charge)" = '{"value": 85, "unit": "%", "status": "ok"}' ]
  [ "$(field readings.lid_rise.status)" = '"skipped"' ]
  [ "$(field setting.sleep_disabled)" = false ]
  [ "$(field mode)" = null ]
  [ "$(field history.enabled)" = true ]
  [ "$(field capabilities.fans)" = 2 ]
}

@test "on with a timer: mode, since and until as instants" {
  install_it
  run "$CLI" on 90m
  [ "$status" -eq 0 ]
  at 30
  "$GUARD" tick
  status_doc
  [ "$(field on)" = true ]
  [ "$(field mode)" = '"timed"' ]
  [ "$(field since)" = "\"$(date -u -r "$T0" '+%Y-%m-%dT%H:%M:%SZ')\"" ]
  [ "$(field until)" = "\"$(date -u -r $((T0 + 5400)) '+%Y-%m-%dT%H:%M:%SZ')\"" ]
  [ "$(field readings.thermal_pressure.source)" = '"powermetrics"' ]
  [ "$(field setting.sleep_disabled)" = true ]
}

@test "on until off, with the lid closed on battery: the rise is a reading" {
  install_it
  reads batt=battery lid=closed battery=34c
  run "$CLI" on
  at 30
  "$GUARD" tick
  reads battery=36c
  at 60
  "$GUARD" tick
  status_doc
  [ "$(field mode)" = '"indefinite"' ]
  [ "$(field until)" = null ]
  [ "$(field readings.lid_rise)" = '{"value": 2.0, "unit": "C", "over_s": 30, "window_s": 600, "status": "ok"}' ]
}

@test "a heartbeat older than three intervals is stale; a loop that is not loaded is not-running" {
  install_it
  "$GUARD" tick
  at 90
  status_doc
  [ "$(field guard.health)" = '"ok"' ]
  at 91
  status_doc
  [ "$(field guard.health)" = '"stale"' ]
  rm -f "$FAKE_DIR/launchctl-loaded"
  status_doc
  [ "$(field guard.health)" = '"not-running"' ]
  [ "$(field guard.loop)" = '"not-loaded"' ]
}

@test "no pass recorded yet: no-heartbeat" {
  install_it
  status_doc
  [ "$(field guard.health)" = '"no-heartbeat"' ]
  [ "$(field readings.at)" = null ]
}

@test "after a trip: last_off names the rule, with trip true" {
  install_it
  run "$CLI" on 2h
  reads battery=46c
  at 30
  "$GUARD" tick
  at 40
  status_doc
  [ "$(field on)" = false ]
  [ "$(field last_off)" = "{\"reason\": \"battery-hot\", \"trip\": true, \"detail\": \"battery at 46.00 C (limit 45 C)\", \"at\": \"$(date -u -r $((T0 + 30)) '+%Y-%m-%dT%H:%M:%SZ')\"}" ]
}

@test "after lidguard off and after the timer: last_off with trip false" {
  install_it
  run "$CLI" on 2h
  at 10
  run "$CLI" off
  status_doc
  [ "$(field last_off.reason)" = '"asked"' ]
  [ "$(field last_off.trip)" = false ]
  run "$CLI" on 2m
  at 200
  "$GUARD" tick
  status_doc
  [ "$(field last_off.reason)" = '"timer"' ]
  [ "$(field last_off.trip)" = false ]
}

@test "a refusal is kept until the next successful on" {
  install_it
  reads thermal=heavy
  run "$CLI" on 2h
  [ "$status" -eq 2 ]
  status_doc
  [ "$(field refused.reason)" = '"thermal-heavy"' ]
  [ "$(field refused.detail)" = '"thermal pressure is Heavy"' ]
  run "$CLI" on 30h
  [ "$status" -eq 2 ]
  status_doc
  [ "$(field refused.reason)" = '"too-long"' ]
  reads thermal=nominal
  run "$CLI" on 2h
  [ "$status" -eq 0 ]
  status_doc
  [ "$(field refused)" = null ]
}

@test "a desktop: battery, charge and lid are absent, not unread" {
  install_it
  reads batt=desktop battery=empty lid=empty
  "$GUARD" tick
  status_doc
  [ "$(field readings.battery_temperature.status)" = '"absent"' ]
  [ "$(field readings.charge.status)" = '"absent"' ]
  [ "$(field readings.lid.status)" = '"absent"' ]
  [ "$(field readings.power_source.status)" = '"ok"' ]
  [ "$(field capabilities.laptop)" = false ]
}

@test "a laptop whose battery stops answering: unread" {
  install_it
  "$GUARD" tick
  reads battery=none
  at 30
  "$GUARD" tick
  status_doc
  [ "$(field readings.battery_temperature)" = '{"value": null, "unit": "C", "status": "unread"}' ]
}

@test "thresholds: every key with its value, default and range; the guard's notes" {
  install_it
  write_conf BATTERY_HOT_C=43 MAX_HOURS=99
  status_doc
  [ "$(field thresholds.values.BATTERY_HOT_C)" = '{"value": 43, "default": 45, "min": 35, "max": 50}' ]
  [ "$(field thresholds.values.MAX_HOURS)" = '{"value": 12, "default": 12, "min": 1, "max": 24}' ]
  [ "$(field thresholds.values.FAN_CONTROL)" = '{"value": 0, "default": 0, "min": 0, "max": 1}' ]
  [ "$(field thresholds.values.HISTORY_DAYS)" = '{"value": 7, "default": 7, "min": 1, "max": 30}' ]
  [[ "$(field thresholds.notes)" == *"MAX_HOURS 99 is outside 1 to 24"* ]]
  [ "$(field guard.interval_s)" = 30 ]
}

@test "lock: immediate, off, unknown, or the delay in seconds" {
  install_it
  status_doc
  [ "$(field lock)" = '"immediate"' ]
  reads lock=300
  status_doc
  [ "$(field lock)" = 300 ]
  reads lock=off
  status_doc
  [ "$(field lock)" = '"off"' ]
  reads lock=garbled
  status_doc
  [ "$(field lock)" = '"unknown"' ]
}

@test "passwordless: on and working through sudo -n, or on but asking" {
  install_it
  status_doc
  [ "$(field guard.passwordless)" = '{"on": false, "working": false}' ]
  run "$CLI" passwordless on
  [ "$status" -eq 0 ]
  status_doc
  [ "$(field guard.passwordless)" = '{"on": true, "working": true}' ]
  touch "$FAKE_DIR/sudo-needs-password"
  status_doc
  [ "$(field guard.passwordless)" = '{"on": true, "working": false}' ]
}

@test "fans: each control state" {
  install_it
  reads smc=auto
  status_doc
  [ "$(field fans.control)" = '"off"' ]
  [ "$(field fans.write_path)" = '"apple-silicon"' ]
  [ "$(field fans.fans.0)" = '{"index": 0, "actual_rpm": 1503, "min_rpm": 1499, "max_rpm": 5348, "target_rpm": 1500, "mode": "auto"}' ]
  write_conf FAN_CONTROL=1
  status_doc
  [ "$(field fans.control)" = '"ready"' ]
  [ "$(field fans.detail)" = null ]
  reads smc=unsupported
  status_doc
  [ "$(field fans.control)" = '"unsupported"' ]
  [ "$(field fans.write_path)" = null ]
  reads smc=nofans
  status_doc
  [ "$(field fans.control)" = '"no-fans"' ]
  [ "$(field capabilities.fans)" = 0 ]
  reads smc=none
  status_doc
  [ "$(field fans.control)" = '"unreadable"' ]
  [ "$(field fans.fans)" = '[]' ]
  reads smc=garbled
  status_doc
  [ "$(field fans.control)" = '"unreadable"' ]
  rm -f "$LIDGUARD_SMC"
  status_doc
  [ "$(field fans.control)" = '"no-helper"' ]
}

@test "fans: a helper others can write is not offered" {
  install_it
  reads smc=auto
  chmod 775 "$LIDGUARD_SMC"
  status_doc
  [ "$(field fans.control)" = '"no-helper"' ]
  [[ "$(field fans.detail)" == *"writable by group or others"* ]]
}

@test "fans: held by lidguard, with the hold's end" {
  install_it
  reads smc=auto
  write_conf FAN_CONTROL=1
  run "$CLI" fan 3000
  [ "$status" -eq 0 ]
  status_doc
  [ "$(field fans.held)" = "{\"rpm\": 3000, \"until\": \"$(date -u -r $((T0 + 1800)) '+%Y-%m-%dT%H:%M:%SZ')\"}" ]
  [ "$(field fans.fans.0.mode)" = '"manual"' ]
}

@test "history: the extent and the bytes on disk" {
  install_it
  "$GUARD" tick
  at 30
  "$GUARD" tick
  status_doc
  [ "$(field history.oldest)" = "\"$(date -u -r "$T0" '+%Y-%m-%dT%H:%M:%SZ')\"" ]
  [ "$(field history.newest)" = "\"$(date -u -r $((T0 + 30)) '+%Y-%m-%dT%H:%M:%SZ')\"" ]
  [ "$(field history.bytes)" = "$(wc -c <"$LIDGUARD_STATE_DIR/history.jsonl" | tr -d ' ')" ]
}

@test "a corrupt last pass or last-off file gives nulls, never invalid JSON" {
  install_it
  printf '{"t":1800000000,"kind":"pass","on":false,"thermal":"Boiling","battery_c":"hot","charge_pct":250,"power":"solar","lid":"ajar","laptop":true}\n' >"$LIDGUARD_STATE_DIR/last-pass.json"
  printf 'reason=bored\nat=x\ntrip=maybe\ndetail="quotes" and \\ back\n' >"$LIDGUARD_STATE_DIR/last-off"
  printf 'reason=battery-low\nat=1800000000\ndetail=say "no" \\ twice\n' >"$LIDGUARD_STATE_DIR/last-refused"
  status_doc
  [ "$(field readings.thermal_pressure.value)" = null ]
  [ "$(field readings.battery_temperature.value)" = null ]
  [ "$(field readings.charge.value)" = null ]
  [ "$(field last_off)" = null ]
  [ "$(field refused.detail)" = '"say \"no\" \\ twice"' ]
}

@test "status takes only --json" {
  run "$CLI" status --yaml
  [ "$status" -eq 64 ]
  run "$CLI" status --json extra
  [ "$status" -eq 64 ]
}
