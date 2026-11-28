#!/bin/zsh
# Builds a SwiftPM executable and wraps it into a signed .app bundle — no Xcode needed.
# Usage: scripts/bundle.sh <package-dir> <product> <bundle-id> [entitlements.plist]
# Output: <package-dir>/build/<product>.app
set -euo pipefail

PKG_DIR=${1:?package dir}; PRODUCT=${2:?product}; BUNDLE_ID=${3:?bundle id}; ENTITLEMENTS=${4:-}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
KC="$HOME/Library/Keychains/peek-dev.keychain-db"

"$ROOT/scripts/make-dev-cert.sh" >/dev/null
security unlock-keychain -p peek-dev "$KC"
IDENTITY=$(security find-identity -p codesigning "$KC" | awk '/"Peek Dev"/ {print $2; exit}')

cd "$PKG_DIR"
swift build -c release --product "$PRODUCT"
BIN=$(swift build -c release --show-bin-path)/"$PRODUCT"

APP="build/$PRODUCT.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$PRODUCT"
[[ -d Resources ]] && cp -R Resources/. "$APP/Contents/Resources/"

INFO="$APP/Contents/Info.plist"
cp Info.plist "$INFO"
plutil -replace CFBundleExecutable -string "$PRODUCT" "$INFO"
plutil -replace CFBundleIdentifier -string "$BUNDLE_ID" "$INFO"
plutil -replace CFBundleName -string "$PRODUCT" "$INFO"

SIGN_ARGS=(--force --options runtime --timestamp=none --keychain "$KC" -s "$IDENTITY")
[[ -n "$ENTITLEMENTS" ]] && SIGN_ARGS+=(--entitlements "$ENTITLEMENTS")
codesign "${SIGN_ARGS[@]}" "$APP"
codesign --verify --strict "$APP"
echo "Built $PKG_DIR/$APP"
