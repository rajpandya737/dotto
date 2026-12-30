#!/bin/zsh
set -euo pipefail
src=${1:A}
dir=${2:A}
app="$dir/Dotto.app"
fail() { print -u2 -r -- "$1"; exit 1; }
validate() {
    [[ -d "$1" && ! -L "$1" && "$(plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" == com.rajpandya.dotto ]] ||
        fail "An unrelated item occupies $1. Nothing was replaced."
    codesign --verify --strict "$1" || fail 'The app signature is invalid.'
}
requirement() { codesign -d -r- "$1" 2>&1 | sed -nE 's/^(# )?designated => //p'; }
mkdir -p "$dir"
stage=$(mktemp -d "$dir/.dotto.XXXXXXXX")
trap 'rm -r -- "$stage"' EXIT
next="$stage/Dotto.app"
ditto "$src" "$next"
validate "$next"
new=$(requirement "$next")
[[ -n "$new" && "$new" != cdhash* ]] || fail 'The new build does not have a stable signing identity.'
if [[ -e "$app" || -L "$app" ]]; then
    validate "$app"
    old=$(requirement "$app")
    if [[ "$old" == cdhash* ]]; then
        print -u2 'Upgrading a legacy copy. macOS may ask you to enable Dotto once more.'
    else
        [[ -n "$old" ]] && codesign --verify -R="$old" "$next" && codesign --verify -R="$new" "$app" ||
            fail 'This update comes from a different signer. The installed copy is unchanged.'
    fi
fi
if pgrep -x -u "$UID" Dotto >/dev/null && [[ "$dir" == "$HOME/Applications" ]]; then
    fail 'Quit Dotto from the menu bar and run the installer again.'
fi
# Swap on the same volume. The old bundle stays in staging until this returns.
swift -e 'import Darwin
let a = CommandLine.arguments[1], b = CommandLine.arguments[2]
let status = renamex_np(a, b, access(b, F_OK) == 0 ? UInt32(RENAME_SWAP) : UInt32(RENAME_EXCL))
if status != 0 { perror("install"); exit(1) }' "$next" "$app"
codesign --verify --strict "$app"
