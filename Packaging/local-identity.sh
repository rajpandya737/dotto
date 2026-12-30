#!/bin/zsh
# Create a signing-only certificate. Never add it as a trusted system root.
set -eu
umask 077
keychain=${DOTTO_KEYCHAIN:-$(security default-keychain -d user | sed 's/^[[:space:]]*"//; s/"$//')}
name="Dotto Local Signing"
find_identity() {
    security find-identity -p codesigning "$keychain" | awk -v name="\"$name\"" 'index($0,name) && !seen++ { print $2 }'
}
existing=$(find_identity)
if [[ -n $existing ]]; then
    print "$existing"
    exit
fi
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
cd "$dir"
export pass=$(/usr/bin/openssl rand -hex 32)
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$name" \
    -keyout key.pem -out cert.pem -addext 'basicConstraints=critical,CA:FALSE' \
    -addext 'keyUsage=critical,digitalSignature' -addext 'extendedKeyUsage=critical,codeSigning' 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey key.pem -in cert.pem -out signing.p12 -passout env:pass
security import signing.p12 -x -k "$keychain" -P "$pass" -T /usr/bin/codesign >&2
find_identity
