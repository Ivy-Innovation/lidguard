# shellcheck shell=bash disable=SC2034,SC2154
# (SC2034: the variables are read by the .bats files; SC2154: bats sets status and output.)
# Shared set-up for the bats suite: a sandbox in the test's temporary directory, every system command a fake from
# test/fakes, every path inside the sandbox. Nothing here touches the real Mac.

REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
FIX="$REPO/test/fixtures"
FAKES="$REPO/test/fakes"
GUARD="$REPO/libexec/lidguard-guard"
CLI="$REPO/bin/lidguard"
T0=1800000000

setup_sandbox() {
  SB="$BATS_TEST_TMPDIR/sb"
  mkdir -p "$SB/fake" "$SB/state" "$SB/install"
  export FAKE_DIR="$SB/fake"
  export LIDGUARD_PMSET="$FAKES/pmset"
  export LIDGUARD_IOREG="$FAKES/ioreg"
  export LIDGUARD_POWERMETRICS="$FAKES/powermetrics"
  export LIDGUARD_OSASCRIPT="$FAKES/osascript"
  export LIDGUARD_LAUNCHCTL="$FAKES/launchctl"
  export LIDGUARD_SUDO="$FAKES/sudo"
  export LIDGUARD_SYSCTL="$FAKES/sysctl"
  export LIDGUARD_SYSADMINCTL="$FAKES/sysadminctl"
  export LIDGUARD_SLEEP="$FAKES/sleep"
  export LIDGUARD_VISUDO="$FAKES/visudo"
  export LIDGUARD_NOTIFYUTIL="$FAKES/notifyutil"
  export LIDGUARD_SW_VERS="$FAKES/sw_vers"
  mkdir -p "$SB/sudoers.d"
  export LIDGUARD_SUDOERS="$SB/sudoers.d/lidguard"
  export LIDGUARD_STATE_DIR="$SB/state"
  export LIDGUARD_LOG="$SB/lidguard.log"
  export LIDGUARD_CONF="$SB/lidguard.conf"
  export LIDGUARD_CONSOLE="$SB/console"
  export LIDGUARD_TRUST_UID
  LIDGUARD_TRUST_UID="$(id -u)"
  export LIDGUARD_ALLOW_NONROOT=1
  export LIDGUARD_NOW=$T0
  export LIDGUARD_GUARD="$SB/install/libexec/lidguard-guard"
  export LIDGUARD_PLIST="$SB/install/LaunchDaemons/io.ivy.lidguard.guard.plist"
  export LIDGUARD_OWNER
  LIDGUARD_OWNER="$(id -un)"
  export LIDGUARD_GROUP
  LIDGUARD_GROUP="$(id -gn)"
  # the fan helper beside the guard, as an install puts it (a fake: nothing here reaches a real SMC)
  mkdir -p "$SB/install/libexec"
  cp "$FAKES/lidguard-smc" "$SB/install/libexec/lidguard-smc"
  export LIDGUARD_SMC="$SB/install/libexec/lidguard-smc"
  export LIDGUARD_SOURCE_SMC="$FAKES/lidguard-smc"
  unset LIDGUARD_INTERACTIVE LIDGUARD_LOOP_MAX SUDO_USER LIDGUARD_HISTORY_SEGMENT_BYTES
  : >"$SB/console"
  echo "BOOT-A" >"$FAKE_DIR/boot-id"
  : >"$FAKE_DIR/arm64"
  reads thermal=nominal therm=real batt=mains battery=30c lid=open pm=sleep-enabled lock=immediate notify=0 smc=none
}

# reads KEY=VARIANT ...: point a fake at a fixture; VARIANT "none" makes that command fail.
reads() {
  local kv key variant prefix target
  for kv in "$@"; do
    key=${kv%%=*}
    variant=${kv#*=}
    case "$key" in
      thermal) prefix=powermetrics; target=powermetrics.txt ;;
      therm) prefix=pmset-therm; target=pmset-therm.txt ;;
      batt) prefix=pmset-batt; target=pmset-batt.txt ;;
      battery) prefix=ioreg-battery; target=ioreg-battery.txt ;;
      lid) prefix=ioreg-lid; target=ioreg-lid.txt ;;
      pm) prefix=pmset-g; target=pmset-g.txt ;;
      lock) prefix=sysadminctl-lock; target=sysadminctl.txt ;;
      smc) prefix=smc; target=smc.json ;;
      notify)
        # the system's thermal pressure notification: a level number, or none
        if [ "$variant" = none ]; then rm -f "$FAKE_DIR/notify-level"; else echo "$variant" >"$FAKE_DIR/notify-level"; fi
        continue
        ;;
      *) echo "reads: unknown key $key" >&2; return 1 ;;
    esac
    if [ "$variant" = none ]; then
      rm -f "$FAKE_DIR/$target"
    else
      [ -f "$FIX/$prefix-$variant.txt" ] || { echo "reads: no fixture $prefix-$variant.txt" >&2; return 1; }
      cp "$FIX/$prefix-$variant.txt" "$FAKE_DIR/$target"
    fi
  done
}

# at SECONDS: the clock for the next guard or CLI call, as an offset from T0.
at() {
  export LIDGUARD_NOW=$((T0 + $1))
}

sleep_disabled() {
  awk '$1 == "SleepDisabled" { print $2 }' "$FAKE_DIR/pmset-g.txt"
}

actions() {
  cat "$FAKE_DIR/actions" 2>/dev/null || true
}

# the pmset changes alone, in order
pm_actions() {
  grep '^pmset' "$FAKE_DIR/actions" 2>/dev/null || true
}

clear_actions() {
  rm -f "$FAKE_DIR/actions" "$FAKE_DIR/notifications" "$FAKE_DIR/sudo-calls" "$FAKE_DIR/sleeps" "$FAKE_DIR/smc-calls" \
    "$FAKE_DIR/powermetrics-calls"
}

state_value() {
  sed -n "s/^$1=//p" "$LIDGUARD_STATE_DIR/state"
}

# arm_now SECONDS|indefinite: switch on through the guard and clear the action record.
arm_now() {
  run "$GUARD" arm "$1"
  [ "$status" -eq 0 ] || { echo "arm failed: $output" >&2; return 1; }
  clear_actions
}

notification_text() {
  # the last argument of the last osascript call
  awk '/^arg: / { last = substr($0, 6) } END { print last }' "$FAKE_DIR/notifications"
}

write_conf() {
  printf '%s\n' "$@" >"$LIDGUARD_CONF"
  chmod 644 "$LIDGUARD_CONF"
}

# the fan writes alone, in order
smc_sets() {
  grep '^smc set' "$FAKE_DIR/actions" 2>/dev/null || true
}

# history_lines: the guard's history, every line (current file only).
history_lines() {
  cat "$LIDGUARD_STATE_DIR/history.jsonl" 2>/dev/null || true
}

# validate SCHEMA FILE: FILE is valid against docs/schema/SCHEMA.schema.json. Uses check-jsonschema, or the jsonschema
# command, whichever is installed (CI installs check-jsonschema); skips the test when neither is.
validate() {
  local schema="$REPO/docs/schema/$1.schema.json"
  if command -v check-jsonschema >/dev/null 2>&1; then
    check-jsonschema --schemafile "$schema" "$2"
  elif command -v jsonschema >/dev/null 2>&1; then
    local out rc=0
    out=$(jsonschema -i "$2" "$schema" 2>&1) || rc=$?
    if [ "$rc" != 0 ]; then printf '%s\n' "$out" | grep -v -e DeprecationWarning -e 'from jsonschema' >&2 || true; fi
    return "$rc"
  else
    skip "no JSON Schema validator (brew install check-jsonschema)"
  fi
}

# lacks PATTERN FILE: fails when FILE holds PATTERN (a bare `! grep` never fails a bats test).
lacks() {
  if grep -q -- "$1" "$2"; then
    echo "found '$1' in $2" >&2
    return 1
  fi
}
