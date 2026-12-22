#!/usr/bin/env bash
# Make the free, self-signed certificate this app is signed with, once.
#
# It proves nothing to Apple, so the first open still needs approving by hand.
# What it buys is the same signer on every build, and that is what macOS ties
# the microphone and accessibility permissions to.
#
# The certificate and its password stay in ~/.andrew-dictate-signing, readable
# by you alone, in a keychain of their own: your login keychain is not touched.
# Back that folder up. A new certificate means granting permissions again.
#
#   ./signing-setup.sh            make the certificate, if there is none
#   ./signing-setup.sh --github   and give it to the release workflow
#   ./signing-setup.sh --github OWNER/REPO
set -euo pipefail

NAME="Andrew Dictate Signing"
DIR="${MUNINN_SIGNING_DIR:-$HOME/.andrew-dictate-signing}"
KEYCHAIN="$DIR/signing.keychain-db"

if [ -f "$DIR/signing.p12" ]; then
  echo "▸ using the certificate already in $DIR"
else
  echo "▸ making a certificate in $DIR"
  umask 077
  mkdir -p "$DIR"
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  /usr/bin/openssl rand -hex 24 | tr -d '\n' > "$DIR/password"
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
  # apple's own openssl: a p12 from a newer one is one `security` won't read.
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -sha256 \
    -config "$TMP/cert.cnf" -keyout "$TMP/key.pem" -out "$TMP/cert.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -name "$NAME" -inkey "$TMP/key.pem" \
    -in "$TMP/cert.pem" -passout "file:$DIR/password" -out "$DIR/signing.p12"
fi

if [ ! -f "$KEYCHAIN" ]; then
  PASSWORD="$(cat "$DIR/password")"
  security create-keychain -p "$PASSWORD" "$KEYCHAIN"
  security set-keychain-settings "$KEYCHAIN"
  security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
  security import "$DIR/signing.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign > /dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$PASSWORD" "$KEYCHAIN" > /dev/null
fi

if [ "${1:-}" = "--github" ]; then
  REPO="${2:-$(git remote get-url origin | sed -E 's#^.*[:/]([^/]+/[^/]+)$#\1#; s#\.git$##')}"
  echo "▸ giving the certificate to $REPO"
  base64 < "$DIR/signing.p12" | tr -d '\n' | gh secret set SIGNING_CERT_P12 -R "$REPO"
  gh secret set SIGNING_CERT_PASSWORD -R "$REPO" < "$DIR/password"
fi
echo "ready: ./build-local.sh signs with it"
