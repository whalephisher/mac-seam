#!/bin/bash
# Creates a self-signed "Mac Seam Dev" code signing identity in its own keychain file. build-app.sh uses it
# automatically, so the app's signature (and its Accessibility permission) stays the same across rebuilds.
# Your login keychain and keychain search list are not touched. Delete the folder below to undo.
set -euo pipefail

DIR="$HOME/Library/Application Support/MacSeam-dev"
KC="$DIR/signing.keychain-db"
PASS="macseam-dev"
NAME="Mac Seam Dev"

if [ -f "$KC" ]; then
    echo "Already exists: $KC"
    exit 0
fi

mkdir -p "$DIR"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$TMP/cert.cnf" \
    -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
openssl pkcs12 -export -legacy -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout "pass:$PASS" 2>/dev/null \
    || openssl pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -out "$TMP/id.p12" -passout "pass:$PASS"

security create-keychain -p "$PASS" "$KC"
security set-keychain-settings "$KC"
security unlock-keychain -p "$PASS" "$KC"
security import "$TMP/id.p12" -k "$KC" -P "$PASS" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple: -s -k "$PASS" "$KC" >/dev/null

echo "Created $NAME in $KC"
