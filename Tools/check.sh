#!/bin/zsh
# Launch a short-lived permission check through LaunchServices so macOS checks the signed app.
set -eu
app="${1:-$HOME/Applications/Dotto.app}"
target=$(mktemp)
trap 'unlink "$target"' EXIT
open -W -n --stdout "$target" "$app" --args --check-permissions
cat "$target"
