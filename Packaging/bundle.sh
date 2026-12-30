#!/bin/zsh
set -eu
cd "${0:A:h:h}"
bin=.build/release/Dotto
[[ -x "$bin" ]] || { echo 'Run ./build.sh first.'; exit 1; }
for file in Sources/Dotto/*.swift Package.swift Package.resolved; do
    [[ "$file" -ot "$bin" ]] || { echo "Rebuild before packaging. $file changed."; exit 1; }
done
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
app="$stage/Dotto.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
cp "$bin" "$app/Contents/MacOS/Dotto"
cp Packaging/Info.plist "$app/Contents/"
cp Packaging/Presspeech-LICENSE "$app/Contents/Resources/"
cp .build/checkouts/FluidAudio/LICENSE "$app/Contents/Resources/FluidAudio-LICENSE"
cp -R .build/checkouts/FluidAudio/ThirdPartyLicenses "$app/Contents/Resources/"
swift Packaging/Icon.swift "$stage/Dotto.iconset"
iconutil -c icns "$stage/Dotto.iconset" -o "$app/Contents/Resources/Dotto.icns"
plutil -lint "$app/Contents/Info.plist" Packaging/entitlements.plist >&2
[[ $(lipo -archs "$bin") == arm64 ]] || exit 1
identity=${DOTTO_SIGNING_IDENTITY:-$(Packaging/local-identity.sh)}
[[ -n $identity && $identity != '-' ]] || { echo 'A reusable signing identity is required.' >&2; exit 1; }
args=()
if [[ -n ${DOTTO_KEYCHAIN:-} ]]; then args=(--keychain "$DOTTO_KEYCHAIN"); fi
if [[ -n ${DOTTO_NOTARY_PROFILE:-} ]]; then args+=(--timestamp); else args+=(--timestamp=none); fi
codesign --force --sign "$identity" "${args[@]}" --options runtime --entitlements Packaging/entitlements.plist "$app" >&2
codesign --verify --strict --verbose=2 "$app" >&2
print -r -- "$app"
