#!/bin/zsh
# swift test with Command Line Tools only: Testing.framework lives outside the default search path,
# and the CLT ship an empty _Testing_Foundation overlay, so cross-import overlays are disabled.
set -euo pipefail
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
cd "${1:-$(dirname "$0")/../Peek}"
swift test -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays -Xswiftc -F$F -Xlinker -F$F -Xlinker -rpath -Xlinker $F "${@:2}"
