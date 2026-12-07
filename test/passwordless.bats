#!/usr/bin/env bats
# Passwordless operation: the sudoers file the guard writes (content, mode, the visudo check), the refusals, every root
# action of the CLI going through `sudo -n GUARD SUBCOMMAND`, and removal on `passwordless off` and uninstall.

load helper

setup() {
  setup_sandbox
}

install_it() {
  run "$CLI" install
  [ "$status" -eq 0 ] || { echo "$output" >&2; return 1; }
  clear_actions
}

# every recorded sudo call is `sudo -n GUARD ...` (or the probe, `sudo -n -k GUARD version`)
all_sudo_n_guard() {
  local bad
  bad=$(grep -v -E "^sudo -n (-k )?$LIDGUARD_GUARD [a-z-]+( [a-z0-9]+)?$" "$FAKE_DIR/sudo-calls" || true)
  [ -z "$bad" ] || { echo "not through sudo -n GUARD: $bad" >&2; return 1; }
}

@test "passwordless on writes the sudoers file: the user, the guard path, NOPASSWD, nothing else; mode 0440" {
  install_it
  export SUDO_USER
  SUDO_USER=$(id -un)
  run "$CLI" passwordless on
  [ "$status" -eq 0 ]
  [ -f "$LIDGUARD_SUDOERS" ]
  [ "$(stat -f %Lp "$LIDGUARD_SUDOERS")" = 440 ]
  [ "$(stat -f %Su "$LIDGUARD_SUDOERS")" = "$LIDGUARD_OWNER" ]
  local rules
  rules=$(grep -v '^#' "$LIDGUARD_SUDOERS")
  [ "$rules" = "$(printf 'Defaults!%s env_reset\n%s ALL = (root) NOPASSWD: %s' "$LIDGUARD_GUARD" "$SUDO_USER" "$LIDGUARD_GUARD")" ]
  grep -q "^visudo -cf $(dirname "$LIDGUARD_SUDOERS")/.lidguard.[0-9]*$" "$FAKE_DIR/actions"
  [[ "$output" == *"checked: sudo -n runs the guard with no password"* ]]
  # nothing else left in the directory (the temporary file is gone)
  [ "$(ls -A "$(dirname "$LIDGUARD_SUDOERS")")" = lidguard ]
}

@test "the sudoers file the guard writes passes the real visudo -cf" {
  [ -x /usr/sbin/visudo ] || skip "no /usr/sbin/visudo"
  install_it
  export LIDGUARD_VISUDO=/usr/sbin/visudo
  run "$GUARD" passwordless on
  [ "$status" -eq 0 ]
  run /usr/sbin/visudo -cf "$LIDGUARD_SUDOERS"
  [ "$status" -eq 0 ]
}

@test "without SUDO_USER the console user is granted; root and system accounts never are" {
  install_it
  run "$GUARD" passwordless on
  [ "$status" -eq 0 ]
  grep -q "^$(id -un) ALL = (root) NOPASSWD: $LIDGUARD_GUARD$" "$LIDGUARD_SUDOERS"
  rm -f "$LIDGUARD_SUDOERS"
  local bad
  for bad in root _mbsetupuser 'a b' 'x;id' 'Admin'; do
    SUDO_USER=$bad run "$GUARD" passwordless on
    if [ "$bad" = root ]; then
      # root falls back to the console user
      [ "$status" -eq 0 ]
      rm -f "$LIDGUARD_SUDOERS"
    else
      [ "$status" -eq 2 ]
      [ ! -e "$LIDGUARD_SUDOERS" ]
    fi
  done
}

@test "a visudo that rejects the file: nothing installed, no temporary file left, an existing file untouched" {
  install_it
  touch "$FAKE_DIR/visudo-fail"
  run "$GUARD" passwordless on
  [ "$status" -eq 1 ]
  [[ "$output" == *"visudo rejected the sudoers file"* ]]
  [[ "$output" == *"syntax error"* ]]
  [ ! -e "$LIDGUARD_SUDOERS" ]
  [ -z "$(ls -A "$(dirname "$LIDGUARD_SUDOERS")")" ]
  grep -q 'ERROR: passwordless: visudo rejected' "$LIDGUARD_LOG"
  # an earlier good file stays as it was
  rm -f "$FAKE_DIR/visudo-fail"
  run "$GUARD" passwordless on
  cp "$LIDGUARD_SUDOERS" "$BATS_TEST_TMPDIR/good"
  touch "$FAKE_DIR/visudo-fail"
  run "$GUARD" passwordless on
  [ "$status" -eq 1 ]
  cmp "$LIDGUARD_SUDOERS" "$BATS_TEST_TMPDIR/good"
}

@test "refused when the guard sits under a directory others can write" {
  local open="$BATS_TEST_TMPDIR/open"
  mkdir -p "$open/libexec"
  cp "$GUARD" "$open/libexec/lidguard-guard"
  chmod 755 "$open/libexec" "$open/libexec/lidguard-guard"
  chmod 777 "$open"
  export LIDGUARD_GUARD="$open/libexec/lidguard-guard"
  run "$GUARD" passwordless on
  [ "$status" -eq 2 ]
  [[ "$output" == *"$open is writable by group or others"* ]]
  [ ! -e "$LIDGUARD_SUDOERS" ]
  # the CLI refuses before it asks the guard
  run "$CLI" passwordless on
  [ "$status" -eq 1 ]
  [[ "$output" == *"writable by group or others"* ]]
  [ ! -e "$LIDGUARD_SUDOERS" ]
}

@test "refused when the guard file itself is writable by others, or is a link" {
  install_it
  chmod 777 "$(dirname "$LIDGUARD_GUARD")"
  run "$GUARD" passwordless on
  [ "$status" -eq 2 ]
  chmod 755 "$(dirname "$LIDGUARD_GUARD")"
  chmod 775 "$LIDGUARD_GUARD"
  run "$GUARD" passwordless on
  [ "$status" -eq 2 ]
  [ ! -e "$LIDGUARD_SUDOERS" ]
  chmod 755 "$LIDGUARD_GUARD"
  ln -s "$LIDGUARD_GUARD" "$(dirname "$LIDGUARD_GUARD")/link"
  LIDGUARD_GUARD="$(dirname "$LIDGUARD_GUARD")/link" run "$GUARD" passwordless on
  [ "$status" -eq 2 ]
  [ ! -e "$LIDGUARD_SUDOERS" ]
}

@test "refused when the guard path could break the sudoers line" {
  local odd="$BATS_TEST_TMPDIR/a,b"
  mkdir -p "$odd"
  cp "$GUARD" "$odd/lidguard-guard"
  LIDGUARD_GUARD="$odd/lidguard-guard" run "$GUARD" passwordless on
  [ "$status" -eq 2 ]
  [[ "$output" == *"may hold only letters"* ]]
}

@test "install --passwordless installs and enables passwordless" {
  run "$CLI" install --passwordless
  [ "$status" -eq 0 ]
  [ -f "$LIDGUARD_SUDOERS" ]
  run "$CLI" install --frobnicate
  [ "$status" -eq 64 ]
}

@test "with passwordless on, every root action of the CLI goes through sudo -n GUARD" {
  install_it
  run "$CLI" passwordless on
  clear_actions
  run "$CLI" on 2h
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 1 ]
  grep -q "^sudo -n $LIDGUARD_GUARD arm 7200$" "$FAKE_DIR/sudo-calls"
  run "$CLI" kick
  [ "$status" -eq 0 ]
  [[ "$output" == *"pass: thermal=Nominal"* ]]
  grep -q "^sudo -n $LIDGUARD_GUARD kick$" "$FAKE_DIR/sudo-calls"
  run "$CLI" status
  [ "$status" -eq 0 ]
  [[ "$output" == *"passwordless: on"* ]]
  [[ "$output" == *"loop: running (pid 4242)"* ]]
  [[ "$output" == *"now: thermal=Nominal"* ]]
  grep -q "^sudo -n $LIDGUARD_GUARD status$" "$FAKE_DIR/sudo-calls"
  run "$CLI" off
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
  grep -q "^sudo -n $LIDGUARD_GUARD disarm$" "$FAKE_DIR/sudo-calls"
  run "$CLI" passwordless off
  [ "$status" -eq 0 ]
  grep -q "^sudo -n $LIDGUARD_GUARD passwordless off$" "$FAKE_DIR/sudo-calls"
  [ ! -e "$LIDGUARD_SUDOERS" ]
  all_sudo_n_guard
}

@test "uninstall with passwordless on runs through sudo -n and removes the sudoers file" {
  install_it
  run "$CLI" passwordless on
  run "$CLI" on 2h
  clear_actions
  run "$CLI" uninstall
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 0 ]
  [ ! -e "$LIDGUARD_SUDOERS" ]
  [ ! -e "$LIDGUARD_GUARD" ]
  [ ! -e "$LIDGUARD_PLIST" ]
  [ ! -e "$LIDGUARD_STATE_DIR" ]
  grep -q "^sudo -n $LIDGUARD_GUARD uninstall$" "$FAKE_DIR/sudo-calls"
  all_sudo_n_guard
}

@test "without passwordless, root actions use plain sudo (a password prompt), never -n" {
  install_it
  run "$CLI" on 2h
  run "$CLI" off
  run "$CLI" kick
  run "$CLI" status
  [ "$(grep -c "^sudo $LIDGUARD_GUARD " "$FAKE_DIR/sudo-calls")" -eq 3 ]
  run grep -q -- '-n' "$FAKE_DIR/sudo-calls"
  [ "$status" -ne 0 ]
}

@test "a sudoers file that sudo -n does not honour: the CLI falls back to a prompt" {
  install_it
  run "$CLI" passwordless on
  touch "$FAKE_DIR/sudo-needs-password"
  clear_actions
  run "$CLI" on 2h
  [ "$status" -eq 0 ]
  [ "$(sleep_disabled)" = 1 ]
  grep -q "^sudo -n -k $LIDGUARD_GUARD version$" "$FAKE_DIR/sudo-calls"
  grep -q "^sudo $LIDGUARD_GUARD arm 7200$" "$FAKE_DIR/sudo-calls"
  run "$CLI" status
  [[ "$output" == *"sudo -n still asks for a password"* ]]
}

@test "passwordless on when sudo -n still asks: reported as a failure" {
  install_it
  touch "$FAKE_DIR/sudo-needs-password"
  run "$CLI" passwordless on
  [ "$status" -eq 1 ]
  [[ "$output" == *"sudo -n still asks for a password"* ]]
}

@test "passwordless on needs the guard installed" {
  run "$CLI" passwordless on
  [ "$status" -eq 1 ]
  [[ "$output" == *"the guard is not installed"* ]]
  [ ! -e "$LIDGUARD_SUDOERS" ]
}

@test "uninstall without the guard still removes a leftover sudoers file" {
  echo stale >"$LIDGUARD_SUDOERS"
  run "$CLI" uninstall
  [ "$status" -eq 0 ]
  [ ! -e "$LIDGUARD_SUDOERS" ]
}

@test "the guard's uninstall never deletes a copy that is not the installed guard" {
  install_it
  local copy="$BATS_TEST_TMPDIR/copy/lidguard-guard"
  mkdir -p "$(dirname "$copy")"
  cp "$GUARD" "$copy"
  LIDGUARD_GUARD="$copy" run "$copy" uninstall
  [ "$status" -eq 0 ]
  [ -f "$copy" ]
  [ ! -e "$LIDGUARD_PLIST" ]
}
