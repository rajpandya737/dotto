#!/bin/zsh
set -eu
cd "${0:A:h}"
fixture=$(mktemp -d "${TMPDIR:-/tmp}/dotto-test.XXXXXXXX")
trap 'rm "$fixture"/speech.{aiff,wav} 2>/dev/null || true; rmdir "$fixture"' EXIT
say -v Samantha -o "$fixture/speech.aiff" 'The quick brown fox jumps over the lazy dog.'
afconvert -f WAVE -d LEI16@48000 -c 1 "$fixture/speech.aiff" "$fixture/speech.wav"
frameworks="$(xcode-select -p)/Library/Developer/Frameworks"
flags=()
if [[ -d "$frameworks/Testing.framework" ]]; then
    flags=(-Xswiftc -F -Xswiftc "$frameworks" -Xlinker -rpath -Xlinker "$frameworks"
           -Xlinker -rpath -Xlinker "${frameworks:h}/usr/lib")
fi
DOTTO_TEST_WAV="$fixture/speech.wav" swift test -c release --disable-xctest --enable-swift-testing \
    --disable-automatic-resolution --disable-index-store -j 2 "${flags[@]}"
zsh Tests/installer.zsh
