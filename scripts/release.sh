#!/bin/bash
# Build, sign, notarise and package a lidguard release into dist/ (gitignored).
#
#   scripts/release.sh --identity SHA1 --keys FILE [--no-dmg]
#
# SHA1 is a "Developer ID Application" identity's hash from `security find-identity -v -p codesigning`. FILE is a JSON
# file with submit.production.ios.ascApiKeyPath, ascApiKeyId and ascApiKeyIssuerId (an eas.json): the App Store
# Connect API key notarytool signs in with. The values are read into variables and never printed.
#
# It writes, for the VERSION in bin/lidguard:
#   dist/lidguard-VERSION.tar.gz      the CLI source tree of HEAD plus the signed, notarised fan helper (the formula's)
#   dist/lidguard-app-VERSION.zip     lidguard.app, signed with the hardened runtime, notarised and stapled (the cask's)
#   dist/lidguard-app-VERSION.dmg     the app and an Applications link, signed, notarised and stapled
#   dist/lidguard.dmg                 the same disk image, unversioned, so the site can link to releases/latest/download
#   dist/SHA256SUMS
# The tarball leaves out app/, Formula/ and Casks/, so filling the formula's and cask's sha256 afterwards does not
# change what was released. It needs a clean tree: the tarball is HEAD, not the working copy.

set -euo pipefail
cd "$(dirname "$0")/.."

identity=""
keys=""
dmg=1
while [ $# -gt 0 ]; do
  case "$1" in
    --identity) identity=${2:-}; shift 2 ;;
    --keys) keys=${2:-}; shift 2 ;;
    --no-dmg) dmg=0; shift ;;
    *) echo "usage: scripts/release.sh --identity SHA1 --keys FILE [--no-dmg]" >&2; exit 64 ;;
  esac
done
[ -n "$identity" ] && [ -f "$keys" ] || { echo "usage: scripts/release.sh --identity SHA1 --keys FILE [--no-dmg]" >&2; exit 64; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "release: the tree has changes; commit them first" >&2; exit 1; }

read_key() { python3 -c "import json, sys; print(json.load(open(sys.argv[1]))['submit']['production']['ios'][sys.argv[2]])" "$keys" "$1"; }
KEY_PATH=$(read_key ascApiKeyPath)
KEY_ID=$(read_key ascApiKeyId)
ISSUER=$(read_key ascApiKeyIssuerId)
[ -f "$KEY_PATH" ] || { echo "release: the API key file named in $keys is missing" >&2; exit 1; }

VERSION=$(bin/lidguard version | sed -n 's/^lidguard //p')
[ -n "$VERSION" ] || { echo "release: no version in bin/lidguard" >&2; exit 1; }
DIST=$PWD/dist
WORK=$DIST/work
rm -rf "$DIST"
mkdir -p "$WORK"

sign() { codesign --force --sign "$identity" --options runtime --timestamp "$@"; }

# notarise FILE NAME: submit FILE (a zip or a dmg) and wait; on anything but Accepted, print the log and stop.
notarise() {
  local file=$1 name=$2 out id status
  echo "== notarise $name"
  out=$(xcrun notarytool submit "$file" --key "$KEY_PATH" --key-id "$KEY_ID" --issuer "$ISSUER" --wait --output-format json) || true
  id=$(printf '%s' "$out" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("id", ""))')
  status=$(printf '%s' "$out" | python3 -c 'import json, sys; print(json.load(sys.stdin).get("status", ""))')
  echo "$name: submission $id: $status"
  printf '%s %s %s\n' "$name" "$id" "$status" >>"$WORK/notarisation.txt"
  if [ "$status" != Accepted ]; then
    [ -z "$id" ] || xcrun notarytool log "$id" --key "$KEY_PATH" --key-id "$KEY_ID" --issuer "$ISSUER"
    exit 1
  fi
}

echo "== fan helper (universal)"
make -B smc >/dev/null
sign --identifier io.ivy.lidguard.smc libexec/lidguard-smc
codesign --verify --strict --verbose=1 libexec/lidguard-smc
ditto -c -k --keepParent libexec/lidguard-smc "$WORK/lidguard-smc.zip"
notarise "$WORK/lidguard-smc.zip" lidguard-smc

echo "== app"
LIDGUARD_APP_VERSION=$VERSION app/build.sh >/dev/null
APP=$WORK/lidguard.app
ditto app/build/lidguard.app "$APP"
sign "$APP"
codesign --verify --strict --deep --verbose=1 "$APP"
ditto -c -k --keepParent "$APP" "$WORK/lidguard-app-submit.zip"
notarise "$WORK/lidguard-app-submit.zip" lidguard.app
xcrun stapler staple -q "$APP"
xcrun stapler validate "$APP"
spctl -a -vv "$APP"
ditto -c -k --keepParent "$APP" "$DIST/lidguard-app-$VERSION.zip"

if [ "$dmg" = 1 ]; then
  echo "== dmg"
  mkdir -p "$WORK/dmg"
  ditto "$APP" "$WORK/dmg/lidguard.app"
  ln -s /Applications "$WORK/dmg/Applications"
  hdiutil create -quiet -volname "lidguard $VERSION" -srcfolder "$WORK/dmg" -fs HFS+ -format UDZO -ov \
    "$DIST/lidguard-app-$VERSION.dmg"
  sign "$DIST/lidguard-app-$VERSION.dmg"
  notarise "$DIST/lidguard-app-$VERSION.dmg" "lidguard-app-$VERSION.dmg"
  xcrun stapler staple -q "$DIST/lidguard-app-$VERSION.dmg"
  xcrun stapler validate "$DIST/lidguard-app-$VERSION.dmg"
  spctl -a -vv -t open --context context:primary-signature "$DIST/lidguard-app-$VERSION.dmg"
  # the same disk image under a name that does not change, for releases/latest/download/lidguard.dmg
  cp -p "$DIST/lidguard-app-$VERSION.dmg" "$DIST/lidguard.dmg"
fi

echo "== tarball"
SRC=$WORK/lidguard-$VERSION
mkdir -p "$SRC"
git archive --format=tar HEAD -- . ':(exclude)app' ':(exclude)Formula' ':(exclude)Casks' | tar -x -C "$SRC"
cp -p libexec/lidguard-smc "$SRC/libexec/lidguard-smc"
# newer than its source, so a `make` in the tree keeps the signed helper rather than rebuilding it
touch "$SRC/libexec/lidguard-smc"
COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname root --gname wheel -czf "$DIST/lidguard-$VERSION.tar.gz" -C "$WORK" "lidguard-$VERSION"

(cd "$DIST" && if [ -f lidguard.dmg ]; then shasum -a 256 lidguard-* lidguard.dmg; else shasum -a 256 lidguard-*; fi >SHA256SUMS)
echo "== done"
cat "$DIST/SHA256SUMS"
