#!/usr/bin/env bats
# lidguard install and uninstall in the sandbox, the LaunchDaemon templates, and the independent reset job that enables
# sleep again when the guard has gone (a Homebrew uninstall has no hook to switch lidguard off).

load helper

setup() {
  setup_sandbox
}

plist_json() {
  plutil -convert json -o - "$1"
}

# Run a rendered plist's ProgramArguments the way launchd would at load (the guard's loop stops after one pass).
run_job() {
  export LIDGUARD_LOOP_MAX=1
  local plist=$1 n i args=()
  n=$(plist_json "$plist" | /usr/bin/python3 -c 'import json,sys; print(len(json.load(sys.stdin)["ProgramArguments"]))')
  for ((i = 0; i < n; i++)); do
    args+=("$(plutil -extract "ProgramArguments.$i" raw -o - "$plist")")
  done
  run "${args[@]}"
}

@test "the guard template runs the loop, kept alive, with no StartInterval" {
  local g="$REPO/launchd/io.ivy.lidguard.guard.plist"
  run plutil -lint "$g" "$REPO/launchd/io.ivy.lidguard.reset.plist"
  [ "$status" -eq 0 ]
  [ "$(plutil -extract Label raw -o - "$g")" = io.ivy.lidguard.guard ]
  [ "$(plutil -extract ProgramArguments.0 raw -o - "$g")" = /bin/bash ]
  [ "$(plutil -extract ProgramArguments.2 raw -o - "$g")" = loop ]
  run plutil -extract ProgramArguments.3 raw -o - "$g"
  [ "$status" -ne 0 ]
  [ "$(plutil -extract KeepAlive raw -o - "$g")" = true ]
  [ "$(plutil -extract RunAtLoad raw -o - "$g")" = true ]
  [ "$(plutil -extract ThrottleInterval raw -o - "$g")" = 10 ]
  [ "$(plutil -extract ProcessType raw -o - "$g")" = Standard ]
  run plutil -extract StartInterval raw -o - "$g"
  [ "$status" -ne 0 ]
}

@test "the reset template keeps its 5-minute StartInterval and RunAtLoad" {
  [ "$(plutil -extract RunAtLoad raw -o - "$REPO/launchd/io.ivy.lidguard.reset.plist")" = true ]
  [ "$(plutil -extract StartInterval raw -o - "$REPO/launchd/io.ivy.lidguard.reset.plist")" = 300 ]
}

@test "install copies the guard, renders both plists and bootstraps both jobs" {
  run "$CLI" install
  [ "$status" -eq 0 ]
  [ -x "$LIDGUARD_GUARD" ]
  cmp "$GUARD" "$LIDGUARD_GUARD"
  [ -f "$LIDGUARD_PLIST" ]
  local reset
  reset="$(dirname "$LIDGUARD_PLIST")/io.ivy.lidguard.reset.plist"
  [ -f "$reset" ]
  run plutil -lint "$LIDGUARD_PLIST" "$reset"
  [ "$status" -eq 0 ]
  [ "$(plutil -extract ProgramArguments.1 raw -o - "$LIDGUARD_PLIST")" = "$LIDGUARD_GUARD" ]
  [ "$(plutil -extract ProgramArguments.2 raw -o - "$LIDGUARD_PLIST")" = loop ]
  [ "$(plutil -extract StandardErrorPath raw -o - "$LIDGUARD_PLIST")" = "$LIDGUARD_LOG" ]
  [ "$(plutil -extract ProgramArguments.3 raw -o - "$reset")" = "$LIDGUARD_GUARD" ]
  [ "$(plutil -extract ProgramArguments.4 raw -o - "$reset")" = "$LIDGUARD_PLIST" ]
  lacks '__' "$LIDGUARD_PLIST"
  lacks '__[A-Z_]*__' "$reset"
  grep -q "launchctl bootstrap system $LIDGUARD_PLIST" "$FAKE_DIR/actions"
  grep -q "launchctl bootstrap system $reset" "$FAKE_DIR/actions"
  [ "$(stat -f %Lp "$LIDGUARD_GUARD")" = 755 ]
  [ "$(stat -f %Lp "$LIDGUARD_PLIST")" = 644 ]
}

@test "every install step goes through sudo with the root owner" {
  export LIDGUARD_OWNER=root LIDGUARD_GROUP=wheel
  export LIDGUARD_SUDO="$BATS_TEST_TMPDIR/recording-sudo"
  printf '#!/bin/bash\necho "sudo $*" >>"$FAKE_DIR/sudo-calls"\nexit 0\n' >"$LIDGUARD_SUDO"
  chmod +x "$LIDGUARD_SUDO"
  run "$CLI" install
  [ "$status" -eq 0 ]
  grep -q "^sudo install -m 755 -o root -g wheel .*libexec/lidguard-guard $LIDGUARD_GUARD$" "$FAKE_DIR/sudo-calls"
  grep -q "^sudo install -m 644 -o root -g wheel .* $LIDGUARD_PLIST$" "$FAKE_DIR/sudo-calls"
  # the fan helper goes beside the guard, root-owned, since the guard runs it as root
  grep -q "^sudo install -m 755 -o root -g wheel .*lidguard-smc $LIDGUARD_SMC$" "$FAKE_DIR/sudo-calls"
}

@test "install copies the fan helper beside the guard; without a built helper it says so and carries on" {
  rm -f "$LIDGUARD_SMC"
  run "$CLI" install
  [ "$status" -eq 0 ]
  cmp "$FAKES/lidguard-smc" "$LIDGUARD_SMC"
  [ "$(stat -f %Lp "$LIDGUARD_SMC")" = 755 ]
  rm -f "$LIDGUARD_SMC"
  export LIDGUARD_SOURCE_SMC="$SB/nowhere"
  export LIDGUARD_SOURCE_GUARD="$GUARD"
  # a checkout copy without the build: copy the CLI where ../libexec has the guard but no helper
  mkdir -p "$SB/co/bin" "$SB/co/libexec" "$SB/co/launchd"
  cp "$CLI" "$SB/co/bin/lidguard"
  cp "$GUARD" "$SB/co/libexec/lidguard-guard"
  cp "$REPO"/launchd/*.plist "$SB/co/launchd/"
  run "$SB/co/bin/lidguard" install
  [ "$status" -eq 0 ]
  [[ "$output" == *"the fan helper is not built (run make first)"* ]]
  [ ! -e "$LIDGUARD_SMC" ]
}

@test "install over a helper already in place (make install's layout) sets owner and mode instead of copying onto itself" {
  export LIDGUARD_OWNER=root LIDGUARD_GROUP=wheel
  export LIDGUARD_SUDO="$BATS_TEST_TMPDIR/recording-sudo"
  printf '#!/bin/bash\necho "sudo $*" >>"$FAKE_DIR/sudo-calls"\nexit 0\n' >"$LIDGUARD_SUDO"
  chmod +x "$LIDGUARD_SUDO"
  export LIDGUARD_SOURCE_SMC="$LIDGUARD_SMC"
  run "$CLI" install
  [ "$status" -eq 0 ]
  grep -q "^sudo chown root:wheel $LIDGUARD_SMC$" "$FAKE_DIR/sudo-calls"
  run grep -q "^sudo install -m 755 .* $LIDGUARD_SMC$" "$FAKE_DIR/sudo-calls"
  [ "$status" -ne 0 ]
}

@test "install refuses a guard path under a directory others can write" {
  local open="$BATS_TEST_TMPDIR/open"
  mkdir -p "$open"
  chmod 777 "$open"
  export LIDGUARD_GUARD="$open/libexec/lidguard-guard"
  run "$CLI" install
  [ "$status" -eq 1 ]
  [[ "$output" == *"writable by group or others"* ]]
  [ ! -e "$LIDGUARD_GUARD" ]
}

@test "install refuses a path with characters that could break the plist" {
  export LIDGUARD_GUARD="$BATS_TEST_TMPDIR/a&b/lidguard-guard"
  run "$CLI" install
  [ "$status" -eq 1 ]
  [[ "$output" == *"may hold only letters"* ]]
}

@test "install reports a launchctl failure" {
  touch "$FAKE_DIR/fail-bootstrap"
  run "$CLI" install
  [ "$status" -eq 1 ]
  [[ "$output" == *"launchctl could not load"* ]]
}

@test "install over a running guard retries a bootstrap launchd refuses once (Bootstrap failed: 5)" {
  touch "$FAKE_DIR/fail-bootstrap-once"
  run "$CLI" install
  [ "$status" -eq 0 ]
  [[ "$output" == *"trying again"* ]]
  [ "$(grep -c "launchctl bootstrap system $LIDGUARD_PLIST" "$FAKE_DIR/actions")" -eq 2 ]
  grep -q "^sleep " "$FAKE_DIR/sleeps"
  [ -e "$FAKE_DIR/launchctl-loaded" ]
}

@test "the reset job does nothing while the guard and its plist are in place" {
  run "$CLI" install
  reads pm=sleep-disabled
  clear_actions
  run_job "$(dirname "$LIDGUARD_PLIST")/io.ivy.lidguard.reset.plist"
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 1 ]
  [ -z "$(pm_actions)" ]
}

@test "a missing guard binary: the reset job enables sleep at the next boot" {
  run "$CLI" install
  run "$CLI" on 2h
  [ "$(sleep_disabled)" = 1 ]
  rm -f "$LIDGUARD_GUARD"
  run_job "$(dirname "$LIDGUARD_PLIST")/io.ivy.lidguard.reset.plist"
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
  [ "$(pm_actions | tail -n 1)" = "pmset -a disablesleep 0" ]
}

@test "a missing guard plist: the reset job enables sleep too" {
  run "$CLI" install
  run "$CLI" on 2h
  rm -f "$LIDGUARD_PLIST"
  run_job "$(dirname "$LIDGUARD_PLIST")/io.ivy.lidguard.reset.plist"
  [ "$(sleep_disabled)" = 0 ]
}

@test "the guard job itself, run as launchd would at boot, resets a leftover disablesleep" {
  run "$CLI" install
  reads pm=sleep-disabled
  run_job "$LIDGUARD_PLIST"
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
  grep -q 'loop: started, a pass every 30 s' "$LIDGUARD_LOG"
}

@test "uninstall switches off, unloads both jobs and removes the files" {
  run "$CLI" install
  run "$CLI" on 2h
  local reset
  reset="$(dirname "$LIDGUARD_PLIST")/io.ivy.lidguard.reset.plist"
  run "$CLI" uninstall
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
  [ ! -e "$LIDGUARD_GUARD" ]
  [ ! -e "$LIDGUARD_PLIST" ]
  [ ! -e "$reset" ]
  [ ! -e "$LIDGUARD_STATE_DIR" ]
  grep -q 'launchctl bootout system/io.ivy.lidguard.guard' "$FAKE_DIR/actions"
  grep -q 'launchctl bootout system/io.ivy.lidguard.reset' "$FAKE_DIR/actions"
  [[ "$output" == *"Left in place: the log"* ]]
}

@test "uninstall with no guard present still enables sleep" {
  reads pm=sleep-disabled
  run "$CLI" uninstall
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
}

@test "install twice replaces the jobs cleanly" {
  run "$CLI" install
  run "$CLI" install
  [ "$status" -eq 0 ]
  [ "$(grep -c 'launchctl bootout system/io.ivy.lidguard.guard' "$FAKE_DIR/actions")" -eq 2 ]
}

@test "install over a guard already in place (make install's layout) sets owner and mode instead of copying onto itself" {
  export LIDGUARD_OWNER=root LIDGUARD_GROUP=wheel
  export LIDGUARD_SUDO="$BATS_TEST_TMPDIR/recording-sudo"
  printf '#!/bin/bash\necho "sudo $*" >>"$FAKE_DIR/sudo-calls"\nexit 0\n' >"$LIDGUARD_SUDO"
  chmod +x "$LIDGUARD_SUDO"
  mkdir -p "$(dirname "$LIDGUARD_GUARD")"
  cp "$GUARD" "$LIDGUARD_GUARD"
  export LIDGUARD_SOURCE_GUARD="$LIDGUARD_GUARD"
  run "$CLI" install
  [ "$status" -eq 0 ]
  grep -q "^sudo chown root:wheel $LIDGUARD_GUARD$" "$FAKE_DIR/sudo-calls"
  grep -q "^sudo chmod 755 $LIDGUARD_GUARD$" "$FAKE_DIR/sudo-calls"
  run grep -q "^sudo install -m 755 .* $LIDGUARD_GUARD$" "$FAKE_DIR/sudo-calls"
  [ "$status" -ne 0 ]
}

@test "with an askpass helper and no terminal, every sudo call uses it" {
  export LIDGUARD_SUDO="$BATS_TEST_TMPDIR/recording-sudo"
  printf '#!/bin/bash\necho "sudo $*" >>"$FAKE_DIR/sudo-calls"\nexit 0\n' >"$LIDGUARD_SUDO"
  chmod +x "$LIDGUARD_SUDO"
  export SUDO_ASKPASS=/usr/bin/true
  run "$CLI" install </dev/null
  [ "$status" -eq 0 ]
  [ "$(grep -c . "$FAKE_DIR/sudo-calls")" -gt 0 ]
  run grep -v -q '^sudo -A ' "$FAKE_DIR/sudo-calls"
  [ "$status" -ne 0 ]
}
