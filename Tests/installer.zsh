#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
umask 077
work=$(mktemp -d)
trap 'for key in "$work"/*.keychain-db(N); do security delete-keychain "$key"; done; rm -r -- "$work"' EXIT

# Only the disposable test keychains get test signing ACLs.
test_identity() {
    export DOTTO_KEYCHAIN="$work/$1.keychain-db"
    local secret=$(/usr/bin/openssl rand -hex 24)
    security create-keychain -p "$secret" "$DOTTO_KEYCHAIN"
    identity=$(Packaging/local-identity.sh)
    security set-key-partition-list -S apple-tool:,apple: -s -k "$secret" "$DOTTO_KEYCHAIN" >/dev/null
    [[ -n "$identity" && "$(Packaging/local-identity.sh)" == "$identity" ]]
}
sign_fixture() {
    plutil -replace CFBundleVersion -string "$1" "$bundle/Contents/Info.plist"
    codesign -f -s "$identity" --keychain "$DOTTO_KEYCHAIN" --timestamp=none "$bundle"
}
bundle="$work/build/Dotto.app"
mkdir -p "$bundle/Contents/MacOS"
cp Packaging/Info.plist "$bundle/Contents/"
cp /usr/bin/true "$bundle/Contents/MacOS/Dotto"
dest="$work/Applications"
test_identity first
mkdir -p "$work/legacy"
ditto "$bundle" "$work/legacy/Dotto.app"
codesign -f -s - --timestamp=none "$work/legacy/Dotto.app"
sign_fixture 1
Packaging/install-bundle.sh "$bundle" "$work/legacy"
codesign --verify --strict "$work/legacy/Dotto.app"
Packaging/install-bundle.sh "$bundle" "$dest"
sign_fixture 2
Packaging/install-bundle.sh "$bundle" "$dest"
test_identity second
sign_fixture 3
if Packaging/install-bundle.sh "$bundle" "$dest"; then exit 1; fi
[[ "$(plutil -extract CFBundleVersion raw "$dest/Dotto.app/Contents/Info.plist")" == 2 ]]
codesign --verify --strict "$dest/Dotto.app"
mkdir -p "$work/other/Dotto.app"
if Packaging/install-bundle.sh "$bundle" "$work/other"; then exit 1; fi
print 'Legacy migration, fresh install, update, signer mismatch and occupied destination passed.'
