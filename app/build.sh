#!/bin/bash
# Build and test lidguard.app, the menu-bar app, from the command line.
#
#   app/build.sh              unit tests, then a universal (arm64 and x86_64) release build, ad-hoc signed
#   app/build.sh --no-test    the build only
#   app/build.sh --render     also draw every menu state into app/build/states (for review against the mockup)
#
# The app lands at app/build/lidguard.app. Developer ID signing and notarisation are the release script's, with the
# shipper's certificate; this build signs ad hoc so it runs on this Mac.

set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
PKG=$HERE/macos
OUT=$HERE/build
APP=$OUT/lidguard.app
VERSION=${LIDGUARD_APP_VERSION:-0.3.0}
BUILD_NUMBER=${LIDGUARD_APP_BUILD:-$(git -C "$HERE" rev-list --count HEAD 2>/dev/null || echo 1)}

test=1
render=0
for arg in "$@"; do
  case "$arg" in
    --no-test) test=0 ;;
    --render) render=1 ;;
    *) echo "usage: app/build.sh [--no-test] [--render]" >&2; exit 64 ;;
  esac
done

if [ "$test" = 1 ]; then
  echo "== unit tests"
  swift test --package-path "$PKG" 2>&1 | grep -E "error|failed|Executed [0-9]+ tests" | tail -n 20
  # swift test's own status, not grep's
  swift test --package-path "$PKG" --skip-build >/dev/null 2>&1 || { echo "app/build.sh: unit tests failed" >&2; exit 1; }
fi

echo "== build (universal, release)"
swift build --package-path "$PKG" -c release --arch arm64 --arch x86_64 --product lidguard 2>&1 | tail -n 1
swift build --package-path "$PKG" -c release --product lidguard-assets 2>&1 | tail -n 1
BIN=$PKG/.build/apple/Products/Release/lidguard
ASSETS_TOOL=$PKG/.build/release/lidguard-assets

echo "== assets"
rm -rf "$OUT/Assets.xcassets" "$OUT/generated" "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT/generated"
cp -R "$PKG/Resources/Assets.xcassets" "$OUT/Assets.xcassets"
"$ASSETS_TOOL" "$OUT/generated" >/dev/null
mv "$OUT/generated/AppIcon.appiconset" "$OUT/Assets.xcassets/"
# the glyphs' SVG sources sit beside the app, redrawn from the same geometry on every build
mkdir -p "$PKG/Resources/glyphs"
cp "$OUT/generated/glyphs/"*.svg "$PKG/Resources/glyphs/"
xcrun actool "$OUT/Assets.xcassets" --compile "$APP/Contents/Resources" --platform macosx \
  --minimum-deployment-target 14.0 --app-icon AppIcon --output-partial-info-plist "$OUT/actool.plist" \
  --warnings --errors --notices --output-format human-readable-text | grep -v -E '^/\* com.apple.actool.compilation-results \*/$|^$|Contents/Resources/|actool.plist' || true
[ -f "$APP/Contents/Resources/Assets.car" ] || { echo "app/build.sh: actool wrote no Assets.car" >&2; exit 1; }

echo "== bundle"
cp "$BIN" "$APP/Contents/MacOS/lidguard"
# drop the debug map, which names the build machine's object files by their absolute paths
strip -S "$APP/Contents/MacOS/lidguard"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD_NUMBER/" "$PKG/Resources/Info.plist" >"$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null
printf 'APPL????' >"$APP/Contents/PkgInfo"
# IBM Plex (SIL Open Font License), found through ATSApplicationFontsPath
mkdir -p "$APP/Contents/Resources/Fonts"
cp "$PKG/Resources/Fonts/"*.ttf "$PKG/Resources/Fonts/OFL.txt" "$APP/Contents/Resources/Fonts/"
codesign --force --sign - --options runtime --timestamp=none "$APP"
codesign --verify --strict "$APP"
echo "architectures: $(lipo -archs "$APP/Contents/MacOS/lidguard")"

if [ "$render" = 1 ]; then
  echo "== states"
  "$APP/Contents/MacOS/lidguard" --render-states "$OUT/states"
fi

echo "built $APP ($VERSION, build $BUILD_NUMBER, ad-hoc signed)"
