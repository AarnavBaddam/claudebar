#!/bin/bash
# One-time: creates a self-signed "ClaudeBar Local Signing" code-signing
# identity in your login keychain. `make` signs with it, so the app keeps the
# same identity across rebuilds and macOS keeps its Accessibility permission.
# Remove later with: security delete-identity -c "ClaudeBar Local Signing"
set -euo pipefail
if security find-identity -p codesigning | grep -q '"ClaudeBar Local Signing"'; then
  echo "Identity already exists."; exit 0
fi
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/cnf" <<'EOF'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=ClaudeBar Local Signing
[ext]
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
basicConstraints=critical,CA:false
EOF
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$tmp/key.pem" -out "$tmp/cert.pem" -config "$tmp/cnf" 2>/dev/null
/usr/bin/openssl pkcs12 -export -out "$tmp/id.p12" -inkey "$tmp/key.pem" \
  -in "$tmp/cert.pem" -passout pass:claudebar
security import "$tmp/id.p12" -k "$HOME/Library/Keychains/login.keychain-db" \
  -P claudebar -T /usr/bin/codesign
echo "Created. Run 'make install', then allow ClaudeBar once in Accessibility settings."
