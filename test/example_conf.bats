#!/usr/bin/env bats
# The shipped example config must parse cleanly and match the defaults.

load helper

setup() {
  setup_sandbox
}

@test "etc/lidguard.conf.example parses with no notes and equals the defaults" {
  run "$GUARD" config
  local defaults=$output
  cp "$REPO/etc/lidguard.conf.example" "$LIDGUARD_CONF"
  chmod 644 "$LIDGUARD_CONF"
  run "$GUARD" config
  [ "$status" -eq 0 ]
  [[ "$output" != *"config:"* ]]
  [ "$output" = "$defaults" ]
}
