#!/bin/bash
# One-off: create a self-signed code-signing identity called "TrackballRemapper Dev"
# in your login keychain, so permission grants survive rebuilds more robustly than
# the pinned-requirement ad-hoc fallback.
#
# macOS will ask for your login password (to import) and may ask for admin rights
# (to trust the certificate for code signing). Run it yourself:
#
#   ! scripts/make-dev-cert.sh
set -euo pipefail

NAME="TrackballRemapper Dev"
if security find-identity -v -p codesigning | grep -q "$NAME"; then
  echo "Identity '$NAME' already exists."
  exit 0
fi

# Use macOS's own openssl (LibreSSL). Homebrew's OpenSSL 3 and 4 write PKCS12 files with algorithms that macOS's `security import`
# cannot read ("MAC verification failed during PKCS12 import").
OPENSSL=/usr/bin/openssl

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/openssl.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

"$OPENSSL" req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/openssl.cnf"
"$OPENSSL" pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -out "$TMP/id.p12" -passout pass:trk -name "$NAME"

security import "$TMP/id.p12" -k ~/Library/Keychains/login.keychain-db -P trk \
  -T /usr/bin/codesign
security add-trusted-cert -r trustRoot -p codeSign \
  -k ~/Library/Keychains/login.keychain-db "$TMP/cert.pem"

echo "Created '$NAME'. Rebuild with scripts/build-app.sh and it will be used automatically."
