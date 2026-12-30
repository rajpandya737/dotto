#!/bin/zsh
# Exercise installation without opening an app or touching the user's permissions.
set -euo pipefail
cd "${0:A:h:h}"
work=$(mktemp -d "${TMPDIR:-/tmp}/dotto-installer.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
xcrun swiftc Packaging/Install.swift Sources/Dotto/ModelHashes.swift Sources/Dotto/ModelStore.swift -o "$work/install"

incoming="$work/Dotto.app"
installed="$work/Applications/Dotto.app"
mkdir -p "$incoming/Contents/MacOS" "${installed:h}"
cp Packaging/Info.plist "$incoming/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "test.dotto.$(uuidgen)" "$incoming/Contents/Info.plist"
echo 'print("installer fixture")' > "$work/main.swift"
xcrun swiftc "$work/main.swift" -o "$incoming/Contents/MacOS/Dotto"
codesign -f -s - "$incoming"

warning='The app signature changed.'
first=$("$work/install" app "$installed")
[[ "$first" != *"$warning"* ]]
ditto "$installed" "$incoming"
same=$("$work/install" app "$installed")
[[ "$same" != *"$warning"* ]]
ditto "$installed" "$incoming"
plutil -replace CFBundleVersion -string 2 "$incoming/Contents/Info.plist"
codesign -f -s - "$incoming"
changed=$("$work/install" app "$installed")
[[ "$changed" == *"$warning"* ]]
[[ $(plutil -extract CFBundleVersion raw "$installed/Contents/Info.plist") == 2 ]]
codesign --verify --strict "$installed"
print 'Installer passed: first install, identical update, changed signature.'
