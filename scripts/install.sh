#!/bin/zsh
# Builds Peek and installs it to /Applications (the copy that opens at login), then launches it.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
"$ROOT/scripts/build-peek.sh"
pkill -x Peek || true
rm -rf /Applications/Peek.app
ditto "$ROOT/Peek/build/Peek.app" /Applications/Peek.app
codesign --verify --strict /Applications/Peek.app
open /Applications/Peek.app
echo "Installed /Applications/Peek.app"
