#!/bin/zsh
set -eu
cd "${0:A:h}"
mkdir -p .build
# Only the signed bundle path goes to stdout, for install.sh.
swift build -c release --disable-automatic-resolution --disable-index-store -j 2 >&2
./Packaging/bundle.sh
