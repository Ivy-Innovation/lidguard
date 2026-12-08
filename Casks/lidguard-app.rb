# Homebrew cask for lidguard.app, the menu-bar app. The repository is its own tap:
#   brew tap Ivy-Innovation/lidguard https://github.com/Ivy-Innovation/lidguard
#   brew install --cask lidguard-app
#
# The app is a thin client of the lidguard command, so the cask depends on the formula. On a release, set version,
# and sha256 from dist/SHA256SUMS (lidguard-app-VERSION.zip: the signed, notarised and stapled app).
cask "lidguard-app" do
  version "0.2.0"
  sha256 "505ec5d0086e9d582b9847d5ea95f374c4845c7acd324f0053bf873694aee3f2"

  url "https://github.com/Ivy-Innovation/lidguard/releases/download/v#{version}/lidguard-app-#{version}.zip"
  name "lidguard"
  desc "Menu-bar app for lidguard: keep a MacBook running with the lid closed, watched"
  homepage "https://github.com/Ivy-Innovation/lidguard"

  depends_on formula: "ivy-innovation/lidguard/lidguard"
  depends_on macos: :sonoma

  app "lidguard.app"

  # Uninstalling the app also removes the guard, in the safe direction: `lidguard uninstall` switches lid-closed
  # running off, gives the fans back and removes the LaunchDaemons. It runs only if the lidguard command is still
  # there, and a failure never blocks the uninstall (the reset job enables sleep again whenever the guard is gone).
  # Homebrew runs these steps on `brew upgrade` too, so after upgrading the app, run `sudo lidguard install` again
  # (the app's first-run window offers it).
  uninstall early_script: {
              executable:   "/bin/sh",
              args:         [
                "-c",
                "app=\"#{appdir}/lidguard.app/Contents/MacOS/lidguard\"; " \
                "if [ -x \"$app\" ]; then \"$app\" --unregister-login-item; fi; exit 0",
              ],
              must_succeed: false,
            },
            quit:         "io.ivy.lidguard.app",
            script:       {
              executable:   "/bin/sh",
              args:         [
                "-c",
                "for c in #{HOMEBREW_PREFIX}/bin/lidguard /usr/local/bin/lidguard; do " \
                "if [ -x \"$c\" ]; then exec \"$c\" uninstall; fi; done; exit 0",
              ],
              sudo:         true,
              must_succeed: false,
            }

  zap trash: [
    "~/Library/Caches/io.ivy.lidguard.app",
    "~/Library/HTTPStorages/io.ivy.lidguard.app",
    "~/Library/Preferences/io.ivy.lidguard.app.fixture.plist",
    "~/Library/Preferences/io.ivy.lidguard.app.plist",
    "~/Library/Saved Application State/io.ivy.lidguard.app.savedState",
  ]
end
