# Homebrew formula for lidguard. The repository is its own tap.
#
# The url is the release's own tarball (scripts/release.sh writes it to dist/): the CLI source tree plus the fan
# helper, prebuilt as a universal binary, signed with a Developer ID and notarised. On a release, set url and sha256
# from dist/SHA256SUMS.
#
# Users install with:
#   brew tap Ivy-Innovation/lidguard https://github.com/Ivy-Innovation/lidguard
#   brew trust ivy-innovation/lidguard
#   brew install lidguard
#   sudo lidguard install                  (or: sudo lidguard install --passwordless)
# The menu-bar app is the lidguard-app cask in the same tap.
class Lidguard < Formula
  desc "Keep a MacBook running with the lid closed, watched by a root guard"
  homepage "https://github.com/Ivy-Innovation/lidguard"
  url "https://github.com/Ivy-Innovation/lidguard/releases/download/v0.3.0/lidguard-0.3.0.tar.gz"
  sha256 "97d6f03e76017b3d67fb1952a3727fc30a9cd82693b3c43a6f22f03ea3bcdd36"
  license "MIT"

  depends_on :macos

  def install
    # The fan helper comes prebuilt in the release tarball, signed and notarised; it is installed as shipped, so its
    # signature stays intact. (`make smc` builds it from src/lidguard-smc.c for a checkout.)
    bin.install "bin/lidguard"
    libexec.install "libexec/lidguard-guard", "libexec/lidguard-smc"
    (share/"lidguard").install "launchd/io.ivy.lidguard.guard.plist",
                               "launchd/io.ivy.lidguard.reset.plist",
                               "etc/lidguard.conf.example"
  end

  # Homebrew upgrades the command, never the guard's root-owned copy in /usr/local/libexec, and cannot run sudo. So
  # after an upgrade it only says whether that copy is now an older release (reading its version needs no root).
  def post_install
    guard = Pathname("/usr/local/libexec/lidguard-guard")
    return unless guard.executable?

    installed = Utils.safe_popen_read(guard, "version")[/lidguard-guard (\S+)/, 1]
    return if installed.nil? || installed == version.to_s

    opoo "The lidguard guard is #{installed} and this lidguard is #{version}. Update the guard with:\n  sudo lidguard install"
  rescue
    nil
  end

  def caveats
    <<~EOS
      lidguard needs its root guard before `lidguard on` works. Install it once:
        sudo lidguard install

      After `brew upgrade lidguard`, run `sudo lidguard install` again: Homebrew
      updates the command but not the guard's root-owned copy. lidguard status
      and the menu-bar app say when the two releases differ.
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
