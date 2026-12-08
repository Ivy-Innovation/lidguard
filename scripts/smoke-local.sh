#!/bin/bash
# smoke-local.sh: check a real lidguard install end to end on this Mac, after `sudo make install` (or
# `brew install` plus `sudo lidguard install`). It switches lid-closed running on for a few minutes with the lid open,
# and always leaves it off. Keep the lid open and the Mac on mains while it runs.
#
# With passwordless on (`lidguard passwordless on`), every root action is `sudo -n GUARD SUBCOMMAND` and nothing asks
# for a password at all; if sudo -n would need one, the step fails instead of prompting. Without it, the script asks
# for your admin password once at the start and uses plain sudo with the cached credentials.
#
# What it checks, in order:
#   1. lidguard is on PATH and reports a version
#   2. the guard and the reset job are loaded, the guard's loop is running, the plist has KeepAlive and no
#      StartInterval, the files are root-owned and not writable by others (and the sudoers file, with passwordless)
#   3. `lidguard status` says the guard is installed
#   4. `arm 180` disables sleep and writes a timed state; the loop's next pass logs its readings, nothing unread
#      (waiting at most INTERVAL_SECONDS plus 20 s)
#   5. the cadence: at least 3 passes in the 120 s after on, no gap over INTERVAL_SECONDS plus 15 s
#   6. `kick` runs a pass at once
#   7. `disarm` enables sleep again and logs it
#   8. `arm 60` ends by itself: after the minute the loop switches off and logs the timer
#   9. `check-reset`: a stray disablesleep 1 with nothing armed is reset by the loop's next pass
#  10. read-only: the history grew during the run and holds the on and the timer's off, `lidguard status --json` is a
#      lidguard-status/1 document with a healthy guard, `lidguard history --json` has the run's samples, and the fan
#      helper is root-owned and reads the SMC. It never writes a fan.
# Takes about four and a half minutes.

set -u

LABEL=io.ivy.lidguard.guard
RESET_LABEL=io.ivy.lidguard.reset
GUARD=${LIDGUARD_GUARD:-/usr/local/libexec/lidguard-guard}
PLIST=/Library/LaunchDaemons/$LABEL.plist
RESET_PLIST=/Library/LaunchDaemons/$RESET_LABEL.plist
SUDOERS=/etc/sudoers.d/lidguard
STATE=/var/db/lidguard/state
HISTORY=/var/db/lidguard/history.jsonl
SMC=/usr/local/libexec/lidguard-smc
LOG=/var/log/lidguard.log

passed=0
failed=0

check() {
  local what=$1
  shift
  if "$@" >/dev/null 2>&1; then
    echo "  ok    $what"
    passed=$((passed + 1))
  else
    echo "  FAIL  $what"
    failed=$((failed + 1))
  fi
}

# Passwordless when the sudoers file is there and sudo -n runs the guard, ignoring any cached credentials (-k).
PASSWORDLESS=0
if [ -f "$SUDOERS" ] && sudo -n -k "$GUARD" version >/dev/null 2>&1; then PASSWORDLESS=1; fi

# root_guard SUBCOMMAND [ARG]: the only way this script acts as root.
root_guard() {
  if [ "$PASSWORDLESS" = 1 ]; then sudo -n "$GUARD" "$@"; else sudo "$GUARD" "$@"; fi
}

sleep_disabled() {
  pmset -g | awk '$1 == "SleepDisabled" { print $2; exit }'
}

is_sleep_disabled() {
  [ "$(sleep_disabled)" = "$1" ]
}

root_owned_closed() {
  [ "$(stat -f %u "$1")" = 0 ] || return 1
  case "$(stat -f %Lp "$1")" in *[2367]? | *[2367]) return 1 ;; esac
  return 0
}

loop_running() {
  launchctl print "system/$LABEL" 2>/dev/null | grep -q '^[[:space:]]*state = running'
}

plist_value_is() {
  [ "$(plutil -extract "$2" raw -o - "$1" 2>/dev/null)" = "$3" ]
}

no_start_interval() {
  ! plutil -extract StartInterval raw -o - "$1" >/dev/null 2>&1
}

sudoers_closed() {
  [ "$(stat -f %u:%Lp "$1")" = 0:440 ]
}

kick_logs_a_pass() {
  root_guard kick 2>/dev/null | grep -q 'pass: thermal='
}

log_lines() {
  if [ -r "$LOG" ]; then wc -l <"$LOG" | tr -d ' '; else echo 0; fi
}

# log_since N: the log after its first N lines
log_since() {
  tail -n +"$(($1 + 1))" "$LOG" 2>/dev/null
}

# log_has_since N PATTERN [SECONDS]: a line after line N of the log holds PATTERN, waiting up to SECONDS (20) for it
log_has_since() {
  local tries=${3:-20}
  while [ "$tries" -gt 0 ]; do
    log_since "$1" | grep -q -- "$2" && return 0
    tries=$((tries - 1))
    sleep 1
  done
  log_since "$1" | grep -q -- "$2"
}

# no_unread_since N: the passes after line N read every value (no "=?")
no_unread_since() {
  log_since "$1" | grep 'pass:' | grep -q . || return 1
  ! log_since "$1" | grep 'pass:' | grep -q '=?'
}

# pass_times N: the epoch seconds of each pass logged after line N
pass_times() {
  local day time rest
  log_since "$1" | grep 'pass: thermal=' | while read -r day time rest; do
    date -j -f '%Y-%m-%d %H:%M:%S' "$day $time" +%s 2>/dev/null
  done
}

# max_gap: the largest difference between consecutive numbers on stdin
max_gap() {
  awk 'NR > 1 && $1 - prev > gap { gap = $1 - prev } { prev = $1 } END { print gap + 0 }'
}

history_lines() {
  if [ -r "$HISTORY" ]; then wc -l <"$HISTORY" | tr -d ' '; else echo 0; fi
}

smc_reads() {
  "$SMC" read 2>/dev/null | grep -q '^{"schema":"lidguard-smc/1"'
}

# history_has_since N PATTERN: a history line after line N holds PATTERN
history_has_since() {
  tail -n +"$(($1 + 1))" "$HISTORY" 2>/dev/null | grep -q -- "$2"
}

cleanup() {
  if ! root_guard disarm >/dev/null 2>&1 && [ "$PASSWORDLESS" = 0 ]; then sudo pmset -a disablesleep 0; fi
  echo
  echo "sleep setting at exit: SleepDisabled $(sleep_disabled) (0 is normal)"
}
trap cleanup EXIT

echo "lidguard smoke test on macOS $(sw_vers -productVersion), $(uname -m)"
echo "Keep the lid open and the Mac on mains power."
if [ "$PASSWORDLESS" = 1 ]; then
  echo "Passwordless is on: every root action is sudo -n $GUARD ..., and nothing asks for a password."
else
  echo "Passwordless is off: your admin password is asked once."
  sudo -v || exit 1
fi

INTERVAL=$("$GUARD" config 2>/dev/null | sed -n 's/^INTERVAL_SECONDS=//p')
case "$INTERVAL" in '' | *[!0-9]*) INTERVAL=30 ;; esac
PASS_BOUND=$((INTERVAL + 20))
GAP_BOUND=$((INTERVAL + 15))
echo "A pass every $INTERVAL s: the next pass is awaited for at most $PASS_BOUND s."

hist_mark=$(history_lines)

echo
echo "1. the command"
check "lidguard is on PATH" command -v lidguard
check "lidguard version prints a version" sh -c 'lidguard version | grep -q "^lidguard [0-9]"'

echo
echo "2. the installed jobs"
check "the guard job is loaded in launchd" launchctl print "system/$LABEL"
check "the guard's loop is running" loop_running
check "the reset job is loaded in launchd" launchctl print "system/$RESET_LABEL"
check "the guard plist runs the loop" plist_value_is "$PLIST" ProgramArguments.2 loop
check "the guard plist has KeepAlive" plist_value_is "$PLIST" KeepAlive true
check "the guard plist has no StartInterval" no_start_interval "$PLIST"
check "the guard ($GUARD) is root-owned and closed to others" root_owned_closed "$GUARD"
check "the guard plist is root-owned and closed to others" root_owned_closed "$PLIST"
check "the reset plist is root-owned and closed to others" root_owned_closed "$RESET_PLIST"
check "both plists pass plutil -lint" plutil -lint "$PLIST" "$RESET_PLIST"
if [ "$PASSWORDLESS" = 1 ]; then
  check "the sudoers file is root-owned, mode 0440" sudoers_closed "$SUDOERS"
fi
check "the fan helper ($SMC) is root-owned and closed to others" root_owned_closed "$SMC"

echo
echo "3. status"
check "status says the guard is installed" sh -c 'lidguard status | grep -q "^guard: installed"'

echo
echo "4. on for three minutes, and the loop's next pass"
mark=$(log_lines)
on_at=$(date +%s)
root_guard arm 180
check "sleep is disabled" is_sleep_disabled 1
check "the state says timed" grep -q '^mode=timed$' "$STATE"
check "the log records ON" log_has_since "$mark" 'ON: until'
check "the loop made a pass within $PASS_BOUND s" log_has_since "$mark" 'pass: thermal=' "$PASS_BOUND"
check "every reading was taken (none shows ?)" no_unread_since "$mark"
log_since "$mark" | grep 'pass:' | tail -n 1 | sed 's/^/        /'

echo
echo "5. the cadence (120 s from on)"
left=$((on_at + 120 - $(date +%s)))
if [ "$left" -gt 0 ]; then
  echo "        waiting ${left} s ..."
  sleep "$left"
fi
epochs=$(pass_times "$mark")
count=$(printf '%s\n' "$epochs" | grep -c .)
gap=$(printf '%s\n' "$epochs" | max_gap)
echo "        $count passes logged, the largest gap ${gap} s"
check "at least 3 passes in 120 s" test "$count" -ge 3
check "no gap between passes over $GAP_BOUND s" test "$gap" -le "$GAP_BOUND"

echo
echo "6. kick: a pass now"
check "kick logs a pass at once" kick_logs_a_pass

echo
echo "7. off"
mark=$(log_lines)
root_guard disarm
check "sleep is enabled again" is_sleep_disabled 0
check "the state is gone" test ! -e "$STATE"
check "the log records the off" log_has_since "$mark" 'OFF (asked)'

echo
echo "8. timer expiry (up to $((60 + PASS_BOUND)) s)"
mark=$(log_lines)
root_guard arm 60
check "sleep is disabled" is_sleep_disabled 1
echo "        waiting for the minute to pass and the loop's next pass ..."
waited=0
while [ "$waited" -lt $((60 + PASS_BOUND)) ] && is_sleep_disabled 1; do
  sleep 5
  waited=$((waited + 5))
done
check "the guard switched off by itself (after about ${waited} s)" is_sleep_disabled 0
check "the log records the timer" log_has_since "$mark" 'OFF (timer)'

echo
echo "9. the reset of a stray disablesleep (up to $PASS_BOUND s)"
mark=$(log_lines)
check "check-reset: the loop's next pass set it back to 0" root_guard check-reset
check "sleep is enabled" is_sleep_disabled 0
check "the log records the reset" log_has_since "$mark" 'RESET:'

echo
echo "10. history, status --json and the fans (read-only)"
check "the history grew during the run" test "$(history_lines)" -gt "$hist_mark"
check "the history holds the on" history_has_since "$hist_mark" '"kind":"on","mode":"timed"'
check "the history holds the timer's off" history_has_since "$hist_mark" '"kind":"off","reason":"timer","trip":false'
check "status --json is lidguard-status/1 with a healthy guard" \
  sh -c 'lidguard status --json | grep -q "^{\"schema\":\"lidguard-status/1\".*\"health\":\"ok\""'
check "history --json has this run's samples" sh -c 'lidguard history --json --since 10m | grep -q "\"samples\":\[{\"t\":"'
check "the fan helper reads the SMC (or says unsupported)" smc_reads
check "no fan hold was made" test ! -e /var/db/lidguard/fan
lidguard fan 2>/dev/null | sed 's/^/        /'

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
