#!/bin/bash
# smoke-local.sh: check a real lidguard install end to end on this Mac, after `sudo make install` (or
# `brew install` plus `sudo lidguard install`). It asks for your admin password, switches lid-closed running on for a
# few minutes with the lid open, and always leaves it off. Keep the lid open and the Mac on mains while it runs.
#
# What it checks, in order:
#   1. lidguard is on PATH and reports a version
#   2. the guard and the reset job are loaded in launchd, their files root-owned and not writable by others
#   3. `lidguard status` says the guard is installed
#   4. `lidguard on 2m` disables sleep and writes a timed state
#   5. a guard pass (started at once with launchctl kickstart) logs its readings, with nothing unread
#   6. `lidguard off` enables sleep again and logs it
#   7. `lidguard on 1m` ends by itself: after the minute the guard switches off and logs the timer
#   8. a hand-set `pmset disablesleep 1` with nothing asked for is reset by the next guard pass
# Takes about two and a half minutes.

set -u

LABEL=io.ivy.lidguard.guard
RESET_LABEL=io.ivy.lidguard.reset
GUARD=${LIDGUARD_GUARD:-/usr/local/libexec/lidguard-guard}
PLIST=/Library/LaunchDaemons/$LABEL.plist
RESET_PLIST=/Library/LaunchDaemons/$RESET_LABEL.plist
STATE=/var/db/lidguard/state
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

log_lines() {
  if [ -r "$LOG" ]; then wc -l <"$LOG" | tr -d ' '; else echo 0; fi
}

# log_since N: the log after its first N lines
log_since() {
  tail -n +"$(($1 + 1))" "$LOG" 2>/dev/null
}

# log_has_since N PATTERN: a line after line N of the log holds PATTERN
# The guard writes its line after it has acted (and after powermetrics has sampled), so a check right after an
# action can look too early: wait up to 20 s for the line.
log_has_since() {
  local tries=20
  while [ "$tries" -gt 0 ]; do
    log_since "$1" | grep -q -- "$2" && return 0
    tries=$((tries - 1))
    sleep 1
  done
  return 1
}

# no_unread_since N: the passes after line N read every value (no "=?")
no_unread_since() {
  log_since "$1" | grep 'pass:' | grep -q . || return 1
  ! log_since "$1" | grep 'pass:' | grep -q '=?'
}

pass_now() {
  sudo launchctl kickstart "system/$LABEL" >/dev/null 2>&1
  sleep 4
}

cleanup() {
  lidguard off >/dev/null 2>&1 || sudo pmset -a disablesleep 0
  echo
  echo "sleep setting at exit: SleepDisabled $(sleep_disabled) (0 is normal)"
}
trap cleanup EXIT

echo "lidguard smoke test on macOS $(sw_vers -productVersion), $(uname -m)"
echo "Keep the lid open and the Mac on mains power. Your admin password is asked once."
sudo -v || exit 1

echo
echo "1. the command"
check "lidguard is on PATH" command -v lidguard
check "lidguard version prints a version" sh -c 'lidguard version | grep -q "^lidguard [0-9]"'

echo
echo "2. the installed jobs"
check "the guard job is loaded in launchd" sudo launchctl print "system/$LABEL"
check "the reset job is loaded in launchd" sudo launchctl print "system/$RESET_LABEL"
check "the guard ($GUARD) is root-owned and closed to others" root_owned_closed "$GUARD"
check "the guard plist is root-owned and closed to others" root_owned_closed "$PLIST"
check "the reset plist is root-owned and closed to others" root_owned_closed "$RESET_PLIST"
check "both plists pass plutil -lint" plutil -lint "$PLIST" "$RESET_PLIST"

echo
echo "3. status"
check "status says the guard is installed" sh -c 'lidguard status | grep -q "^guard: installed"'

echo
echo "4. on 2m"
mark=$(log_lines)
lidguard on 2m
check "sleep is disabled" is_sleep_disabled 1
check "the state says timed" grep -q '^mode=timed$' "$STATE"
check "the log records ON" log_has_since "$mark" 'ON: until'

echo
echo "5. a guard pass"
mark=$(log_lines)
pass_now
check "the pass logged its readings" log_has_since "$mark" 'pass: thermal='
check "every reading was taken (none shows ?)" no_unread_since "$mark"
log_since "$mark" | grep 'pass:' | tail -n 1 | sed 's/^/        /'

echo
echo "6. off"
mark=$(log_lines)
lidguard off
check "sleep is enabled again" is_sleep_disabled 0
check "the state is gone" test ! -e "$STATE"
check "the log records the off" log_has_since "$mark" 'OFF (asked)'

echo
echo "7. timer expiry (up to two minutes)"
mark=$(log_lines)
lidguard on 1m
check "sleep is disabled" is_sleep_disabled 1
echo "        waiting for the minute to pass and the next guard pass ..."
waited=0
while [ "$waited" -lt 120 ] && is_sleep_disabled 1; do
  sleep 5
  waited=$((waited + 5))
done
check "the guard switched off by itself (after about ${waited} s)" is_sleep_disabled 0
check "the log records the timer" log_has_since "$mark" 'OFF (timer)'

echo
echo "8. the reset of a stray disablesleep"
mark=$(log_lines)
sudo pmset -a disablesleep 1
pass_now
check "the guard set it back to 0" is_sleep_disabled 0
check "the log records the reset" log_has_since "$mark" 'RESET:'

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ]
