# Homebrew cask for lidguard.app, the menu-bar app. The repository is its own tap:
#   brew tap Ivy-Innovation/lidguard https://github.com/Ivy-Innovation/lidguard
#   brew trust ivy-innovation/lidguard
#   brew install --cask lidguard-app
#
# The app is a thin client of the lidguard command, so the cask depends on the formula. On a release, set version,
# and sha256 from dist/SHA256SUMS (lidguard-app-VERSION.zip: the signed, notarised and stapled app).
cask "lidguard-app" do
  version "0.2.2"
  sha256 "13e05da24fa21af902ded858e69bce589163637e76732bb68f0105132a1a3410"

  url "https://github.com/Ivy-Innovation/lidguard/releases/download/v#{version}/lidguard-app-#{version}.zip"
  name "lidguard"
  desc "Menu-bar app for lidguard: keep a MacBook running with the lid closed, watched"
  homepage "https://github.com/Ivy-Innovation/lidguard"

  depends_on formula: "ivy-innovation/lidguard/lidguard"
  depends_on macos: :sonoma

  app "lidguard.app"

  # Removing or upgrading the app leaves the guard alone. The guard belongs to the lidguard formula and
  # `sudo lidguard install`, and Homebrew runs a cask's `uninstall` steps on `brew upgrade` as well as on
  # `brew uninstall`, so nothing here may switch lid-closed running off or remove the LaunchDaemons. On an upgrade the
  # login item is unregistered with the old copy (switch "Open at login" on again in Settings), the app quits, and
  # Homebrew opens the new one.
  uninstall early_script: {
              executable:   "/bin/sh",
              args:         [
                "-c",
                "app=\"#{appdir}/lidguard.app/Contents/MacOS/lidguard\"; " \
                "if [ -x \"$app\" ]; then \"$app\" --unregister-login-item; fi; exit 0",
              ],
              must_succeed: false,
            },
            quit:         "io.ivy.lidguard.app"

  # `brew uninstall --zap --cask lidguard-app` is the one that removes everything: it also runs `lidguard uninstall`,
  # which switches lid-closed running off, gives the fans back and removes the guard and both LaunchDaemons. Homebrew
  # never runs `zap` on an upgrade. It runs only if the lidguard command is still there, and a failure never blocks
  # the zap (the reset job enables sleep again whenever the guard is gone).
  zap script: {
        executable:   "/bin/sh",
        args:         [
          "-c",
          "for c in #{HOMEBREW_PREFIX}/bin/lidguard /usr/local/bin/lidguard; do " \
          "if [ -x \"$c\" ]; then exec \"$c\" uninstall; fi; done; exit 0",
        ],
        sudo:         true,
        must_succeed: false,
      },
      trash:  [
        "~/Library/Caches/io.ivy.lidguard.app",
        "~/Library/HTTPStorages/io.ivy.lidguard.app",
        "~/Library/Preferences/io.ivy.lidguard.app.fixture.plist",
        "~/Library/Preferences/io.ivy.lidguard.app.plist",
        "~/Library/Saved Application State/io.ivy.lidguard.app.savedState",
      ]
end
