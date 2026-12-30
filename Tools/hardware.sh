#!/bin/zsh
set -eu
cd "${0:A:h:h}"
app="$PWD/.build/Dotto Preview.app"
mkdir -p "$app/Contents/MacOS"
cp Packaging/Info.plist "$app/Contents/Info.plist"
plist="$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string com.rajpandya.dotto.preview "$plist"
plutil -replace CFBundleName -string 'Dotto Preview' "$plist"
plutil -replace CFBundleDisplayName -string 'Dotto Preview' "$plist"
plutil -replace NSMicrophoneUsageDescription -string 'Dotto Preview tests microphone startup and discards the samples. No audio is saved.' "$plist"
swiftc -O -swift-version 6 -target arm64-apple-macos14 -parse-as-library Sources/Dotto/{Microphone,EchoCancellation,Shortcut}.swift Tools/Hardware.swift -o "$app/Contents/MacOS/Dotto"
identity=$(Packaging/local-identity.sh)
args=()
if [[ -n ${DOTTO_KEYCHAIN:-} ]]; then args=(--keychain "$DOTTO_KEYCHAIN"); fi
codesign --force --sign "$identity" "${args[@]}" --options runtime --timestamp=none --entitlements Packaging/entitlements.plist "$app"
codesign --verify --strict "$app"
: > .build/hardware.log
: > .build/hardware-errors.log
open -W -n --stdout "$PWD/.build/hardware.log" --stderr "$PWD/.build/hardware-errors.log" "$app" --args "$@"
cat .build/hardware.log
