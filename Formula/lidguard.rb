# Homebrew formula template for lidguard.
#
# FILL ON RELEASE (both are placeholders today):
#   1. ORG in homepage and url: the GitHub organisation that publishes lidguard.
#   2. sha256: run `shasum -a 256` on the release tarball, e.g.
#        curl -sL https://github.com/ORG/lidguard/archive/refs/tags/v0.2.0.tar.gz | shasum -a 256
#
# Users install with:
#   brew tap ORG/lidguard https://github.com/ORG/lidguard
#   brew install lidguard
#   sudo lidguard install                  (or: sudo lidguard install --passwordless)
class Lidguard < Formula
  desc "Keep a MacBook running with the lid closed, with a root guard that switches it off"
  homepage "https://github.com/ORG/lidguard"
  url "https://github.com/ORG/lidguard/archive/refs/tags/v0.2.0.tar.gz"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"
  license "MIT"

  depends_on :macos

  def install
    # The fan helper: one C file, built for this Mac only (ARCHS= empties the universal default).
    system "make", "smc", "ARCHS="
    bin.install "bin/lidguard"
    libexec.install "libexec/lidguard-guard", "libexec/lidguard-smc"
    (share/"lidguard").install "launchd/io.ivy.lidguard.guard.plist",
                               "launchd/io.ivy.lidguard.reset.plist",
                               "etc/lidguard.conf.example"
  end

  def caveats
    <<~EOS
      lidguard needs its root guard before `lidguard on` works. Install it once:
        sudo lidguard install
      This copies the guard and the fan helper to /usr/local/libexec and loads
      two LaunchDaemons from /Library/LaunchDaemons. The guard runs as a loop
      from boot, makes a pass every 30 seconds, and records its readings to a
      week of history (lidguard history).

      Fan control is off by default. Read the README's Fans section before
      setting FAN_CONTROL=1 in /etc/lidguard.conf.

      To never type your password for lidguard again, install with
        sudo lidguard install --passwordless
      (or run `lidguard passwordless on` later). This writes
      /etc/sudoers.d/lidguard, which lets your account run the root-owned guard,
      and nothing else, as root without a password. `lidguard passwordless off`
      and `lidguard uninstall` remove it.

      Homebrew cannot run anything when a formula is removed, so BEFORE
      `brew uninstall lidguard` run:
        lidguard uninstall
      (it also removes the sudoers file, if you turned passwordless on).
      If you forget, the guard keeps running from its own copy and still
      switches lid-closed running off, and if the guard is ever deleted, the
      reset job enables sleep again at the next boot (and every 5 minutes).

      Never put the Mac in a bag or a closed space while lidguard is on.
    EOS
  end

  test do
    assert_match "lidguard #{version}", shell_output("#{bin}/lidguard version")
    assert_match "MAX_HOURS=", shell_output("#{libexec}/lidguard-guard config")
    assert_match "lidguard-smc #{version}", shell_output("#{libexec}/lidguard-smc version")
  end
end
