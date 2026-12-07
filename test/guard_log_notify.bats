#!/usr/bin/env bats
# The log (appended, rotated by size) and the notifications (text passed as an argument, never as AppleScript).

load helper

setup() {
  setup_sandbox
}

@test "the notification text reaches osascript as an argument, quotes and all" {
  run env FAKE_DIR="$FAKE_DIR" bash -c '
    source /dev/stdin <<<"$(sed -n "/^notify()/,/^}/p" "$0")"
    CFG_NOTIFY=1; CONSOLE=$1; LAUNCHCTL=$2; SUDO=$3; OSASCRIPT=$4
    is_uint() { case "$1" in "" | *[!0-9]*) return 1 ;; esac; }
    notify "He said \"stop\" & it'\''s 45\\ C; \$(touch /tmp/x) \`id\` end tell"
  ' "$GUARD" "$LIDGUARD_CONSOLE" "$LIDGUARD_LAUNCHCTL" "$LIDGUARD_SUDO" "$LIDGUARD_OSASCRIPT"
  [ "$status" -eq 0 ]
  [ "$(notification_text)" = "He said \"stop\" & it's 45\\ C; \$(touch /tmp/x) \`id\` end tell" ]
  grep -qx 'arg: on run argv' "$FAKE_DIR/notifications"
  grep -qx 'arg: display notification (item 1 of argv) with title "lidguard" sound name "Funk"' "$FAKE_DIR/notifications"
  grep -qx 'arg: end run' "$FAKE_DIR/notifications"
}

@test "the AppleScript source is fixed: no message text inside any -e statement" {
  arm_now 7200
  reads battery=46c
  at 30
  run "$GUARD" tick
  local scripts
  scripts=$(awk '/^arg: -e$/ { getline; print }' "$FAKE_DIR/notifications")
  [[ "$scripts" != *"battery"* ]]
  [[ "$(notification_text)" == *"battery at 46.00 C"* ]]
}

@test "the notification runs as the console user through launchctl asuser and sudo -u" {
  arm_now 7200
  reads battery=46c
  at 30
  run "$GUARD" tick
  grep -qx "launchctl asuser $(id -u)" "$FAKE_DIR/actions"
  grep -q "^sudo -n -u $(id -un) $LIDGUARD_OSASCRIPT -e on run argv" "$FAKE_DIR/sudo-calls"
}

@test "no notification when the console user is root or the login window" {
  local fake_stat="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$fake_stat"
  for who in "root 0" "loginwindow 88" "_mbsetupuser 248"; do
    rm -f "$FAKE_DIR/notifications"
    run env FAKE_DIR="$FAKE_DIR" WHO="$who" bash -c '
      source /dev/stdin <<<"$(sed -n "/^notify()/,/^}/p" "$0")"
      stat() { echo "$WHO"; }
      CFG_NOTIFY=1; CONSOLE=/dev/null; LAUNCHCTL=$1; SUDO=$2; OSASCRIPT=$3
      is_uint() { case "$1" in "" | *[!0-9]*) return 1 ;; esac; }
      notify "text"
    ' "$GUARD" "$LIDGUARD_LAUNCHCTL" "$LIDGUARD_SUDO" "$LIDGUARD_OSASCRIPT"
    [ "$status" -eq 0 ]
    [ ! -f "$FAKE_DIR/notifications" ]
  done
}

@test "NOTIFY=0 keeps the guard silent" {
  write_conf NOTIFY=0
  arm_now 7200
  reads battery=46c
  at 30
  run "$GUARD" tick
  [ "$(sleep_disabled)" = 0 ]
  [ ! -f "$FAKE_DIR/notifications" ]
}

@test "a failing osascript never stops a switch-off" {
  export LIDGUARD_OSASCRIPT=/usr/bin/false
  arm_now 7200
  reads battery=46c
  at 30
  run "$GUARD" tick
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
}

@test "the log is appended, not rewritten, between passes" {
  arm_now 7200
  local inode_before inode_after
  inode_before=$(stat -f %i "$LIDGUARD_LOG")
  at 30
  run "$GUARD" tick
  at 60
  run "$GUARD" tick
  inode_after=$(stat -f %i "$LIDGUARD_LOG")
  [ "$inode_before" = "$inode_after" ]
  [ "$(wc -l <"$LIDGUARD_LOG")" -eq 3 ]
}

@test "the log rotates by size and keeps three old files" {
  export LIDGUARD_LOG_MAX_BYTES=400
  arm_now indefinite
  local t
  for t in $(seq 30 30 900); do
    at "$t"
    run "$GUARD" tick
  done
  [ -f "$LIDGUARD_LOG" ]
  [ -f "$LIDGUARD_LOG.1" ]
  [ -f "$LIDGUARD_LOG.2" ]
  [ -f "$LIDGUARD_LOG.3" ]
  [ ! -f "$LIDGUARD_LOG.4" ]
  [ "$(stat -f %z "$LIDGUARD_LOG")" -le 800 ]
}

@test "an idle pass writes nothing to the log" {
  at 30
  run "$GUARD" tick
  at 60
  run "$GUARD" tick
  [ ! -s "$LIDGUARD_LOG" ]
}
