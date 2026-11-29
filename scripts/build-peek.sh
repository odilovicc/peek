#!/bin/zsh
# Builds Peek.app: compiles the ArcFace model once, then bundles + signs.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
MODEL_SRC="$ROOT/Peek/Models/ArcFace.mlpackage"
MODEL_OUT="$ROOT/Peek/Resources/ArcFace.mlmodelc"
"$ROOT/scripts/fetch-model.sh"
if [[ ! -d "$MODEL_OUT" || "$MODEL_SRC" -nt "$MODEL_OUT" ]]; then
  swift "$ROOT/scripts/compile-model.swift" "$MODEL_SRC" "$MODEL_OUT"
fi
"$ROOT/scripts/bundle.sh" "$ROOT/Peek" Peek dev.peek.app "$ROOT/Peek/Peek.entitlements"
