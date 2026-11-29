#!/bin/zsh
# Downloads the face recognition model into Peek/Models. It is NOT part of this repository:
# InsightFace's pretrained weights are licensed for non-commercial research use only.
# Source: Glance's Core ML conversion, pinned to one commit and verified by SHA-256.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
DEST="$ROOT/Peek/Models"
COMMIT=b97f521397ec1197ba17768ba797cae1e628848d
BASE="https://raw.githubusercontent.com/jonnyoo/glance/$COMMIT/glance/Models"
SUMS="$ROOT/scripts/model.sha256"

if [[ -d "$DEST/ArcFace.mlpackage" ]] && (cd "$DEST" && shasum -a 256 -c "$SUMS" >/dev/null 2>&1); then
  exit 0
fi

echo "Downloading ArcFace model (~7 MB) from github.com/jonnyoo/glance"
echo "InsightFace weights: non-commercial research use only."
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
while read -r _ file; do
  mkdir -p "$TMP/${file:h}"
  curl --fail --silent --show-error --location --retry 3 -o "$TMP/$file" "$BASE/$file"
done < "$SUMS"
(cd "$TMP" && shasum -a 256 -c "$SUMS" >/dev/null) || { echo "Checksum mismatch — model not installed"; exit 1; }
mkdir -p "$DEST"
rm -rf "$DEST/ArcFace.mlpackage"
mv "$TMP/ArcFace.mlpackage" "$DEST/"
echo "Model ready"
