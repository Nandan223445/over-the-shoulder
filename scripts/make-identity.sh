#!/bin/bash
# Creates a stable, self-signed code-signing identity in the login keychain (once).
# A stable identity keeps macOS permissions (Screen Recording, Accessibility) across rebuilds;
# ad-hoc signatures change every build and macOS forgets the grant. Uses macOS's own LibreSSL
# (/usr/bin/openssl): a Homebrew OpenSSL 3 writes .p12 files the keychain refuses to import.
set -euo pipefail
NAME="OverTheShoulder Local Signing"
if security find-certificate -c "$NAME" >/dev/null 2>&1; then echo "identity exists: $NAME"; exit 0; fi
DIR=$(mktemp -d); trap 'rm -rf "$DIR"' EXIT
PASS=$(/usr/bin/openssl rand -hex 16)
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
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$DIR/cfg" -keyout "$DIR/key.pem" -out "$DIR/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$DIR/key.pem" -in "$DIR/cert.pem" -out "$DIR/id.p12" -passout "pass:$PASS" 2>/dev/null
# No -T: no program (not even codesign) may use the key without asking you (review decision), so nothing
# else on this Mac can quietly sign itself as OverTheShoulder and inherit its permissions.
security import "$DIR/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$PASS" >/dev/null
echo "created identity: $NAME"
