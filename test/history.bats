#!/usr/bin/env bats
# The history: one JSON line per guard pass, on or off, plus events; rotation by size and age, pruning; and
# `lidguard history`, its ranges, steps, malformed lines and the lidguard-history/1 document.

load helper
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  reads smc=auto
}

# every line of FILE parses as JSON on its own
each_line_is_json() {
  /usr/bin/python3 -c 'import json, sys
for n, line in enumerate(open(sys.argv[1]), 1):
    json.loads(line)' "$1"
}

# pass AT: one guard pass at T0 + AT
pass() {
  at "$1"
  run "$GUARD" tick
  [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }
}

@test "a pass while off records one line of readings, with thermal pressure from the cheap source, and no powermetrics" {
  pass 0
  [ "$(history_lines | wc -l | tr -d ' ')" = 1 ]
  [ "$(history_lines)" = '{"t":1800000000,"kind":"pass","on":false,"thermal":"Nominal","thermal_source":"notify","battery_c":30.00,"charge_pct":85,"power":"mains","lid":"open","sleep_disabled":false,"fan_rpm":[1503,1498],"laptop":true,"lid_rise_c":null,"lid_rise_s":null}' ]
  [ ! -f "$FAKE_DIR/powermetrics-calls" ]
  # the same line is the latest pass, for status --json
  [ "$(cat "$LIDGUARD_STATE_DIR/last-pass.json")" = "$(history_lines)" ]
  # and nothing in the log: a quiet pass stays quiet
  [ ! -s "$LIDGUARD_LOG" ]
  each_line_is_json "$LIDGUARD_STATE_DIR/history.jsonl"
}

@test "the cheap source maps the system's levels 0 to 4, and anything else is unread" {
  local n want
  for n in 0:Nominal 1:Moderate 2:Heavy 3:Trapping 4:Sleeping; do
    reads notify="${n%%:*}"
    pass 0
    want="\"thermal\":\"${n#*:}\",\"thermal_source\":\"notify\""
    [[ "$(tail -n 1 "$LIDGUARD_STATE_DIR/history.jsonl")" == *"$want"* ]]
  done
  for n in 5 10 -1 x none; do
    reads notify="$n"
    pass 0
    [[ "$(tail -n 1 "$LIDGUARD_STATE_DIR/history.jsonl")" == *'"thermal":null,"thermal_source":null'* ]]
  done
}

@test "HISTORY_POWERMETRICS_OFF=1 reads powermetrics while off too" {
  write_conf HISTORY_POWERMETRICS_OFF=1
  pass 0
  [ -f "$FAKE_DIR/powermetrics-calls" ]
  [[ "$(history_lines)" == *'"thermal_source":"powermetrics"'* ]]
}

@test "HISTORY=0: nothing recorded and no readings taken while off; the latest pass is still kept while on" {
  write_conf HISTORY=0
  pass 0
  [ ! -f "$LIDGUARD_STATE_DIR/history.jsonl" ]
  [ ! -f "$LIDGUARD_STATE_DIR/last-pass.json" ]
  [ ! -f "$FAKE_DIR/smc-calls" ]
  arm_now 3600
  pass 30
  [ ! -f "$LIDGUARD_STATE_DIR/history.jsonl" ]
  [[ "$(cat "$LIDGUARD_STATE_DIR/last-pass.json")" == *'"on":true'* ]]
}

@test "events: on, passes, a trip, then the passes off; each line valid JSON" {
  pass 0
  arm_now 3600
  pass 30
  reads battery=46c
  pass 60
  pass 90
  run cat "$LIDGUARD_STATE_DIR/history.jsonl"
  [[ "${lines[0]}" == '{"t":1800000000,"kind":"pass","on":false,'* ]]
  [ "${lines[1]}" = '{"t":1800000000,"kind":"on","mode":"timed","until":1800003600}' ]
  [[ "${lines[2]}" == '{"t":1800000030,"kind":"pass","on":true,"thermal":"Nominal","thermal_source":"powermetrics",'* ]]
  [[ "${lines[3]}" == '{"t":1800000060,"kind":"pass","on":true,'*'"battery_c":46.00,'* ]]
  [ "${lines[4]}" = '{"t":1800000060,"kind":"off","reason":"battery-hot","trip":true,"detail":"battery at 46.00 C (limit 45 C)"}' ]
  [[ "${lines[5]}" == '{"t":1800000090,"kind":"pass","on":false,'* ]]
  [ "${#lines[@]}" -eq 6 ]
  each_line_is_json "$LIDGUARD_STATE_DIR/history.jsonl"
}

@test "events: an indefinite on, the user's off, a refusal and a stray reset" {
  arm_now indefinite
  at 10
  run "$GUARD" disarm
  reads thermal=heavy
  at 20
  run "$GUARD" arm 3600
  [ "$status" -eq 2 ]
  reads thermal=nominal pm=sleep-disabled
  pass 30
  run cat "$LIDGUARD_STATE_DIR/history.jsonl"
  [ "${lines[0]}" = '{"t":1800000000,"kind":"on","mode":"indefinite","until":null}' ]
  [ "${lines[1]}" = '{"t":1800000010,"kind":"off","reason":"asked","trip":false,"detail":"switched off by the user"}' ]
  [ "${lines[2]}" = '{"t":1800000020,"kind":"refused","reason":"thermal-heavy","detail":"thermal pressure is Heavy"}' ]
  [ "${lines[3]}" = '{"t":1800000030,"kind":"reset"}' ]
  [[ "${lines[4]}" == '{"t":1800000030,"kind":"pass","on":false,'* ]]
}

@test "lid closed on battery while on: the rise over the window is recorded" {
  reads batt=battery lid=closed battery=34c
  arm_now 3600
  pass 30
  reads battery=36c
  pass 60
  [[ "$(tail -n 1 "$LIDGUARD_STATE_DIR/history.jsonl")" == *'"lid_rise_c":2.00,"lid_rise_s":30}' ]]
}

@test "rotation by size: the current file moves to history.1.jsonl and reading spans both" {
  export LIDGUARD_HISTORY_SEGMENT_BYTES=600
  local i
  for i in 0 1 2 3 4 5 6; do pass $((i * 30)); done
  [ -f "$LIDGUARD_STATE_DIR/history.1.jsonl" ]
  [ -f "$LIDGUARD_STATE_DIR/history.2.jsonl" ]
  [ "$(cat "$LIDGUARD_STATE_DIR"/history*.jsonl | wc -l | tr -d ' ')" = 7 ]
  # the newest rotated file holds the passes just before the current file's
  [ "$(head -n 1 "$LIDGUARD_STATE_DIR/history.1.jsonl" | line_t)" -lt "$(head -n 1 "$LIDGUARD_STATE_DIR/history.jsonl" | line_t)" ]
  [ "$(head -n 1 "$LIDGUARD_STATE_DIR/history.2.jsonl" | line_t)" -lt "$(head -n 1 "$LIDGUARD_STATE_DIR/history.1.jsonl" | line_t)" ]
  at 300
  run "$CLI" history --json
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$SB/h.json"
  validate lidguard-history "$SB/h.json"
  [ "$(grep -o '"t":18000[0-9]*,"n":1' "$SB/h.json" | wc -l | tr -d ' ')" = 7 ]
}

line_t() {
  sed -n '1s/^{"t":\([0-9]*\),.*/\1/p'
}

@test "rotation by age: a file whose first line is a day old is rotated at the next pass" {
  pass 0
  pass 86399
  [ ! -f "$LIDGUARD_STATE_DIR/history.1.jsonl" ]
  pass 86400
  [ -f "$LIDGUARD_STATE_DIR/history.1.jsonl" ]
  [ "$(wc -l <"$LIDGUARD_STATE_DIR/history.1.jsonl" | tr -d ' ')" = 2 ]
  [ "$(wc -l <"$LIDGUARD_STATE_DIR/history.jsonl" | tr -d ' ')" = 1 ]
}

@test "pruning: rotated files older than HISTORY_DAYS go, newer ones stay" {
  write_conf HISTORY_DAYS=2
  local d=$LIDGUARD_STATE_DIR
  # three rotated days: 3, 2 and 1 days old by their newest line
  printf '{"t":%d,"kind":"reset"}\n' $((T0 - 3 * 86400 - 60)) >"$d/history.3.jsonl"
  printf '{"t":%d,"kind":"reset"}\n' $((T0 - 2 * 86400 + 60)) >"$d/history.2.jsonl"
  printf '{"t":%d,"kind":"reset"}\n' $((T0 - 86400 + 60)) >"$d/history.1.jsonl"
  # the current file is a day old, so this pass rotates it and prunes
  printf '{"t":%d,"kind":"reset"}\n' $((T0 - 86400)) >"$d/history.jsonl"
  pass 0
  [ -f "$d/history.1.jsonl" ] && [ -f "$d/history.2.jsonl" ] && [ -f "$d/history.3.jsonl" ]
  [ ! -f "$d/history.4.jsonl" ]
  # what was 3 days old (now history.4) is gone; 2 days less a minute (now history.3) is kept
  [ "$(line_t <"$d/history.3.jsonl")" = $((T0 - 2 * 86400 + 60)) ]
}

@test "pruning: the whole history stays within HISTORY_MAX_MB, the oldest files going first" {
  write_conf HISTORY_MAX_MB=1
  local d=$LIDGUARD_STATE_DIR
  # two recent rotated files of 600 KB each: over 1 MB together
  awk -v t=$((T0 - 7200)) 'BEGIN { for (i = 0; i < 3000; i++) printf "{\"t\":%d,\"kind\":\"reset\",\"pad\":\"%0170d\"}\n", t, 0 }' >"$d/history.1.jsonl"
  cp "$d/history.1.jsonl" "$d/history.2.jsonl"
  awk -v t=$((T0 - 86400)) 'BEGIN { printf "{\"t\":%d,\"kind\":\"reset\"}\n", t }' >"$d/history.jsonl"
  pass 0
  [ ! -f "$d/history.3.jsonl" ]
  [ -f "$d/history.2.jsonl" ]
  local total
  total=$(cat "$d"/history*.jsonl | wc -c | tr -d ' ')
  [ "$total" -le 1048576 ]
}

@test "history --json with nothing recorded: an empty, valid document" {
  run "$CLI" history --json
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$SB/h.json"
  validate lidguard-history "$SB/h.json"
  [[ "$output" == *'"samples":[],"events":[]'* ]]
  [[ "$output" == *'"passes":0,"malformed":0,"battery_c":null'* ]]
  run "$CLI" history
  [ "$status" -eq 0 ]
  [[ "$output" == *"no readings recorded in this range"* ]]
}

@test "history --since: only the range asked for; the default is 24 h" {
  pass 0
  pass 7200
  pass 90000
  at 90030
  run "$CLI" history --json
  [[ "$output" == *'"since_s":86400'* ]]
  [[ "$output" != *'"t":1800000000,'* ]]
  [[ "$output" == *'"t":1800007200,'* ]]
  [[ "$output" == *'"t":1800090000,'* ]]
  run "$CLI" history --json --since 1h
  [[ "$output" == *'"since_s":3600'* ]]
  [[ "$output" != *'"t":1800007200,'* ]]
  [[ "$output" == *'"t":1800090000,'* ]]
  run "$CLI" history --json --since 2d
  [[ "$output" == *'"t":1800000000,'* ]]
  [[ "$output" == *'"from":"'"$(date -u -r $((T0 + 90030 - 172800)) '+%Y-%m-%dT%H:%M:%SZ')"'"'* ]]
}

@test "history --step 5m: buckets aligned to the epoch, folded towards safety" {
  # T0 is a multiple of 300; nine passes 30 s apart fill one bucket, the tenth starts the next
  pass 0
  reads battery=36c notify=1 batt=battery-16
  pass 30
  reads battery=34c notify=0 batt=mains-15
  local i
  for i in 2 3 4 5 6 7 8 9; do pass $((i * 30)); done
  reads smc=real
  pass 300
  at 330
  run "$CLI" history --json --step 5m
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$SB/h.json"
  validate lidguard-history "$SB/h.json"
  [[ "$output" == *'"step_s":300'* ]]
  [[ "$output" == *'"samples":[{"t":1800000000,"n":10,"on":false,"thermal":"Moderate","battery_c":36,"charge_pct":15,"power":"mains","lid":"open","sleep_disabled":false,"fan_rpm":[1503,1498]},{"t":1800000300,"n":1,'*'"fan_rpm":[4461,4433]}]'* ]]
  # the summary is over every pass, before the step
  [[ "$output" == *'"passes":11'* ]]
  [[ "$output" == *'"battery_c":{"min":30,"max":36,'* ]]
}

@test "history --step 1m, 15m and 1h are accepted; raw is every pass" {
  pass 0
  pass 30
  at 60
  local s
  for s in 1m:60 15m:900 1h:3600 raw:0; do
    run "$CLI" history --json --step "${s%%:*}"
    [ "$status" -eq 0 ]
    [[ "$output" == *"\"step_s\":${s#*:},"* ]]
  done
  [[ "$output" == *'"n":1,'*'"n":1,'* ]]
}

@test "malformed lines are skipped and counted; a torn last line too; the document stays valid" {
  pass 0
  {
    echo 'not json at all'
    echo '{"t":1800000010,"kind":"pass","on":maybe,"thermal":null}'
    echo '{"t":1800000011,"kind":"pass","on":true,"thermal":"Warm","thermal_source":null,"battery_c":30.00,"charge_pct":85,"power":"mains","lid":"open","sleep_disabled":false,"fan_rpm":null}'
    echo '{"t":1800000012,"kind":"off","reason":"bored","trip":false,"detail":"x"}'
    echo '{"t":1800000013,"kind":"fan","mode":"auto","reason":"expired","ok":"yes"}'
    echo '{"t":x,"kind":"reset"}'
    echo ''
  } >>"$LIDGUARD_STATE_DIR/history.jsonl"
  pass 30
  printf '{"t":1800000040,"kind":"pass","on":false,"thermal":"Nom' >>"$LIDGUARD_STATE_DIR/history.jsonl"
  at 60
  run "$CLI" history --json
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$SB/h.json"
  validate lidguard-history "$SB/h.json"
  [[ "$output" == *'"passes":2,"malformed":8,'* ]]
  run "$CLI" history
  [[ "$output" == *"8 malformed lines skipped"* ]]
}

@test "lines outside the range or from the future are left out, not counted as malformed" {
  pass 0
  printf '{"t":%d,"kind":"reset"}\n' $((T0 + 99999)) >>"$LIDGUARD_STATE_DIR/history.jsonl"
  at 30
  run "$CLI" history --json
  [[ "$output" == *'"events":[]'* ]]
  [[ "$output" == *'"malformed":0'* ]]
}

@test "history in words: the counts, the levels, the graphs and the events" {
  pass 0
  arm_now 3600
  reads notify=1
  pass 30
  reads battery=46c
  pass 60
  at 90
  run "$CLI" history
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == "lidguard history: "*"(the last 24 h)" ]]
  [[ "$output" == *"3 passes, 2 of them on; 1 switch-off, 1 by a safety rule"* ]]
  [[ "$output" == *"thermal   Nominal 100%"* ]]
  [[ "$output" == *"battery   30 to 46 C, mean 35.33 C"* ]]
  [[ "$output" == *"fan 0     1503 to 1503 rpm"* ]]
  [[ "$output" == *"▁"*"█"* ]]
  [[ "$output" == *"events"* ]]
  [[ "$output" == *"on, with a timer"* ]]
  [[ "$output" == *"TRIP battery-hot: battery at 46.00 C (limit 45 C)"* ]]
}

@test "history usage errors exit 64 with nothing on stdout" {
  local args
  for args in "--since" "--since 5s" "--since 0m" "--since 31d" "--since 1h30m" "--since abc" "--step" "--step 2m" "--step 5" "--json extra" "--frobnicate"; do
    # shellcheck disable=SC2086
    run --separate-stderr "$CLI" history $args
    [ "$status" -eq 64 ]
    [ -z "$output" ]
  done
}

@test "a history line is a single write of well under PIPE_BUF, even with the longest detail" {
  pass 0
  arm_now 3600
  reads battery=none lid=none batt=garbled thermal=garbled
  local i
  for i in 1 2 3 4 5; do pass $((i * 30)); done
  awk '{ if (length($0) > max) max = length($0) } END { exit !(max < 1024) }' "$LIDGUARD_STATE_DIR/history.jsonl"
  grep -q '"kind":"off","reason":"unread"' "$LIDGUARD_STATE_DIR/history.jsonl"
  each_line_is_json "$LIDGUARD_STATE_DIR/history.jsonl"
}
