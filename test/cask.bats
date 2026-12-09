#!/usr/bin/env bats
# Homebrew runs a cask's `uninstall` steps on `brew upgrade` too, so the cask's uninstall stanza must never remove
# the guard: only `zap` (which an upgrade never runs) may call `lidguard uninstall`.

REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
CASK="$REPO/Casks/lidguard-app.rb"

# stanza NAME: the lines of the cask from the line starting "  NAME " up to the next blank line.
stanza() {
  awk -v name="$1" '$0 ~ "^  " name " " { on = 1 } on && /^$/ { exit } on { print }' "$CASK"
}

@test "the cask's uninstall stanza quits the app and leaves the guard alone" {
  run stanza uninstall
  [ "$status" -eq 0 ]
  [[ "$output" == *'quit:'*'"io.ivy.lidguard.app"'* ]]
  [[ "$output" != *'bin/lidguard'* ]]
  [[ "$output" != *'" uninstall'* ]]
  [[ "$output" != *'sudo:'* ]]
}

@test "only the cask's zap stanza runs lidguard uninstall" {
  run stanza zap
  [ "$status" -eq 0 ]
  [[ "$output" == *'bin/lidguard'* ]]
  [[ "$output" == *'exec \"$c\" uninstall'* ]]
  [[ "$output" == *'sudo:         true'* ]]
  [[ "$output" == *'must_succeed: false'* ]]
  [ "$(grep -c 'bin/lidguard' "$CASK")" -eq 1 ]
}
