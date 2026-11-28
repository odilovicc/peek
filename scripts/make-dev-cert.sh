#!/bin/zsh
# Creates a self-signed code-signing identity "Peek Dev" in a dedicated keychain, so rebuilt
# apps keep a stable designated requirement and macOS TCC permissions (Camera, Accessibility)
# survive rebuilds. Idempotent.
set -euo pipefail

NAME="Peek Dev"
KC="$HOME/Library/Keychains/peek-dev.keychain-db"
KC_PASS="peek-dev"   # protects only this throwaway signing keychain

if security find-identity -p codesigning "$KC" 2>/dev/null | grep -q "$NAME"; then
  echo "Identity '$NAME' already exists"; exit 0
fi

TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CNF
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -out "$TMP/id.p12" -passout pass:p12 2>/dev/null \
  || openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout pass:p12

[[ -f "$KC" ]] || security create-keychain -p "$KC_PASS" "$KC"
security set-keychain-settings "$KC"            # no auto-lock
security unlock-keychain -p "$KC_PASS" "$KC"
security import "$TMP/id.p12" -k "$KC" -P p12 -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KC_PASS" "$KC" >/dev/null
# add to the user search list (keep existing entries)
existing=("${(@f)$(security list-keychains -d user | sed 's/^ *"//; s/"$//')}")
security list-keychains -d user -s "${existing[@]}" "$KC"
echo "Created identity '$NAME' in $KC"
