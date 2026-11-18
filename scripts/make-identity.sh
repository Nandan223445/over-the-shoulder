#!/bin/bash
# Creates a stable, self-signed code-signing identity in the login keychain (once).
# A stable identity keeps macOS permissions (Screen Recording, Accessibility) across rebuilds;
# ad-hoc signatures change every build and macOS forgets the grant.
set -euo pipefail
NAME="OverTheShoulder Local Signing"
if security find-certificate -c "$NAME" >/dev/null 2>&1; then echo "identity exists: $NAME"; exit 0; fi
DIR=$(mktemp -d); trap 'rm -rf "$DIR"' EXIT
PASS=$(openssl rand -hex 16)
cat > "$DIR/cfg" <<CFG
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$NAME
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
CFG
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$DIR/cfg" -keyout "$DIR/key.pem" -out "$DIR/cert.pem" 2>/dev/null
openssl pkcs12 -export -inkey "$DIR/key.pem" -in "$DIR/cert.pem" -out "$DIR/id.p12" -passout "pass:$PASS" 2>/dev/null
security import "$DIR/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" -T /usr/bin/codesign >/dev/null
echo "created identity: $NAME"
