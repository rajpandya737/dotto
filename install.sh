#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
[[ $(uname -sm) == 'Darwin arm64' && $(sw_vers -productVersion | cut -d. -f1) -ge 14 ]] ||
    { print 'Dotto needs macOS 14 or later on Apple silicon.'; exit 1; }
(( EUID != 0 )) || { print 'Run the installer as your regular user.'; exit 1; }
xcrun --find swiftc >/dev/null
if pgrep -x -u "$UID" Dotto >/dev/null; then
    print 'Quit Dotto from the menu bar before installing.'
    exit 1
fi
print 'Building Dotto…'
bundle=$(./build.sh)
[[ "$bundle" == "$PWD"/.build/package.*/Dotto.app && -d "$bundle" ]]
trap 'rm -r -- "${bundle:h}"' EXIT
Packaging/install-bundle.sh "$bundle" "$HOME/Applications"
print 'Installed Dotto. Open its menu bar icon to check permissions.'
open "$HOME/Applications/Dotto.app"
