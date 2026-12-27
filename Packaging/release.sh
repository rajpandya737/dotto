#!/bin/zsh
# Package the app built by ./build.sh. Run in a fresh checkout for a public release.
set -euo pipefail
cd "${0:A:h:h}"

(( $# == 1 )) || { echo "Usage: $0 path/to/Dotto.app" >&2; exit 1; }
app=${1:A}
[[ "${app:t}" == Dotto.app && -d "$app" ]] || { echo 'Pass the Dotto.app path printed by ./build.sh' >&2; exit 1; }
codesign --verify --deep --strict "$app"
plist="$app/Contents/Info.plist"
[[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == com.rajpandya.dotto ]]
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
[[ "$(lipo -archs "$app/Contents/MacOS/Dotto")" == arm64 ]]

stage=$(mktemp -d "$PWD/.build/release-image.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
ditto --noextattr "$app" "$stage/Dotto.app"
ln -s /Applications "$stage/Applications"
codesign --verify --deep --strict "$stage/Dotto.app"

out="$PWD/.build/distribution/$version"
mkdir -p "$out"
name="Dotto-$version-macOS-arm64.dmg"
hdiutil create -quiet -volname "Dotto $version" -fs HFS+ -format UDZO -imagekey zlib-level=9 \
    -srcfolder "$stage" "$out/$name"
hdiutil verify -quiet "$out/$name"
(cd "$out" && shasum -a 256 "$name" > SHA256SUMS)
print -r -- "$out"
