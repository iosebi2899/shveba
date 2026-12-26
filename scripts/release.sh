#!/bin/zsh
# Builds the app and packs it into dist/Shveba-<version>.dmg.
# The app is signed for nobody in particular (ad hoc), so macOS asks people to approve it the first time.
set -euo pipefail
cd "${0:A:h}/.."

./scripts/build.sh
app=build/Shveba.app
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
dmg=dist/Shveba-$version.dmg

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Shveba.app"
# Debug symbols name the folders the app was built in, which is nobody else's business.
strip -S -x "$stage/Shveba.app/Contents/MacOS/Shveba"
codesign --force --sign - "$stage/Shveba.app"
codesign --verify --strict "$stage/Shveba.app"
if grep -aqF "$HOME" -r "$stage"; then
  echo "The app still contains the path $HOME" >&2
  exit 1
fi
ln -s /Applications "$stage/Applications"
cp "Resources/How to open Shveba.txt" "$stage/"

mkdir -p dist
rm -f "$dmg"
hdiutil create -volname Shveba -srcfolder "$stage" -fs APFS -format ULMO -quiet "$dmg"
hdiutil verify -quiet "$dmg"
echo "Built $dmg"
shasum -a 256 "$dmg"
