#!/bin/zsh
# Builds build/Shveba.app. Needs only the Xcode Command Line Tools.
#   --snapshot   builds build/snapshot/Shveba.app, which can also write its screens to PNG files
set -euo pipefail
cd "${0:A:h}/.."

app=build/Shveba.app
flags=(-c release)
if [[ "${1:-}" == --snapshot ]]; then
  app=build/snapshot/Shveba.app
  flags+=(--scratch-path .build/snapshot -Xswiftc -DSNAPSHOT)
fi

swift build "${flags[@]}" --product Shveba
bin=$(swift build "${flags[@]}" --show-bin-path)

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/Shveba" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/Water.metal "$app/Contents/Resources/"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"
echo "Built $app"
