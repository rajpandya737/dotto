#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"

fail() { print -u2 -r -- "$1"; exit 1; }
[[ $(uname -sm) == 'Darwin arm64' && $(sw_vers -productVersion | cut -d. -f1) -ge 14 ]] ||
    fail 'Dotto needs macOS 14 or later on Apple silicon. Run Terminal without Rosetta.'
(( EUID != 0 )) || fail 'Run ./install.sh as your normal user, without sudo.'
xcrun --find swiftc >/dev/null 2>&1 || fail 'Install the Apple developer tools with xcode-select --install.'

app="$HOME/Applications/Dotto.app"
models="$HOME/Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3"
check_destination() {
    if pgrep -x -u "$UID" Dotto >/dev/null; then
        fail 'Quit Dotto from the menu bar before updating it.'
    fi
    if [[ -e "$app" || -L "$app" ]]; then
        [[ ! -L "$app" && $(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist") == com.rajpandya.dotto ]] ||
            fail "Another item already occupies $app. Move it before installing."
    fi
}

check_destination
mkdir -p "${app:h}"
stage=$(mktemp -d "${app:h}/.dotto-install.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
xcrun swiftc Packaging/Install.swift Sources/Dotto/ModelHashes.swift Sources/Dotto/ModelStore.swift -o "$stage/install"
"$stage/install" model "$models"

print 'Building Dotto…'
bundle=$(./build.sh)
[[ "$bundle" == "$PWD"/.build/package.*/Dotto.app && -d "$bundle" ]] || fail 'Missing Dotto build.'
mv "$bundle" "$stage/Dotto.app"
codesign --verify --deep --strict "$stage/Dotto.app"
check_destination
"$stage/install" app "$app"
print -r -- "Installed $app"
print 'Open Dotto from ~/Applications and grant the permissions listed in its menu.'
