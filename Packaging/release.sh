#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
: "${DOTTO_SIGNING_IDENTITY:?Select a Developer ID Application identity.}"
: "${DOTTO_NOTARY_PROFILE:?Set the notarytool Keychain profile.}"
app=$(./build.sh)
codesign --verify --strict "$app"
codesign -dvvv "$app" 2>&1 | grep -q '^Authority=Developer ID Application:'
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
mkdir -p dist
archive="$PWD/dist/Dotto-$version-arm64.zip"
ditto -c -k --keepParent "$app" "$archive"
xcrun notarytool submit "$archive" --keychain-profile "$DOTTO_NOTARY_PROFILE" --wait --output-format plist > .build/notary.plist
[[ "$(plutil -extract status raw .build/notary.plist)" == Accepted ]]
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl -a -t execute -vv "$app"
ditto -c -k --keepParent "$app" "$archive"
(cd dist && shasum -a 256 "${archive:t}" > SHA256SUMS)
print "$archive"
