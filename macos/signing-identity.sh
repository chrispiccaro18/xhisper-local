#!/bin/bash
# Prints a code signing identity's hash and keychain for `make app`, creating
# them on first use. macOS ties the Accessibility and Microphone permissions
# to the signature; an ad hoc one changes with every build, which would reset
# them each time. The self-signed certificate lives in a keychain of its own,
# with a random password kept beside it, and is not added to any trust list.
set -euo pipefail

name="xhisper local signing"
dir="$HOME/Library/Application Support/xhisper/signing"
keychain="$dir/signing.keychain-db"
password_file="$dir/password"

if [ ! -f "$keychain" ]; then
  mkdir -p "$dir"
  chmod 700 "$dir"
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  (umask 077; /usr/bin/openssl rand -hex 24 > "$password_file")
  password=$(< "$password_file")
  cat > "$tmp/cert.conf" <<CONF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $name
[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
CONF
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$tmp/cert.conf" \
    -keyout "$tmp/key.pem" -out "$tmp/cert.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
    -out "$tmp/id.p12" -passout "pass:$password"
  security create-keychain -p "$password" "$tmp/signing.keychain-db"
  security set-keychain-settings "$tmp/signing.keychain-db"
  security import "$tmp/id.p12" -k "$tmp/signing.keychain-db" -P "$password" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$tmp/signing.keychain-db" >/dev/null
  mv "$tmp/signing.keychain-db" "$keychain"
fi

security unlock-keychain -p "$(< "$password_file")" "$keychain"
hash=$(security find-identity -p codesigning "$keychain" | awk '/[0-9A-F]{40}/ { print $2; exit }')
[ -n "$hash" ] || { echo "No signing identity in $keychain" >&2; exit 1; }
echo "$hash"
echo "$keychain"
