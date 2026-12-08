#!/bin/zsh
# Legt ein selbstsigniertes Code-Signatur-Zertifikat „Pavi Local Signing“ im Anmelde-Schlüsselbund an.
# Mit einer festen Signatur erkennt macOS jede neu gebaute Pavi-Version als dieselbe App,
# und erteilte Berechtigungen (Bedienungshilfen, Kamera, Mikrofon …) bleiben erhalten.
# Das Zertifikat gilt nur auf diesem Mac und nur für das Signieren von Pavi.
set -euo pipefail

NAME="Pavi Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
OPENSSL=/usr/bin/openssl   # LibreSSL von macOS: erzeugt .p12, das `security import` sicher versteht

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
  echo "✓ Zertifikat „$NAME“ ist schon vorhanden."
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
chmod 700 "$TMP"

cat > "$TMP/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
[ ext ]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
EOF

echo "▸ Erzeuge Schlüssel und Zertifikat (10 Jahre gültig) …"
$OPENSSL req -new -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null

# Einmal-Passwort nur für die Übergabe an den Schlüsselbund; die Datei wird danach gelöscht.
P12_PASS="$($OPENSSL rand -hex 16)"
$OPENSSL pkcs12 -export -inkey "$TMP/key.pem" -in "$TMP/cert.pem" -name "$NAME" \
  -out "$TMP/pavi.p12" -passout "pass:$P12_PASS" 2>/dev/null

echo "▸ Importiere in den Anmelde-Schlüsselbund …"
# -T: codesign darf den Schlüssel benutzen.
security import "$TMP/pavi.p12" -k "$KEYCHAIN" -P "$P12_PASS" -T /usr/bin/codesign -T /usr/bin/security

echo "✓ Zertifikat „$NAME“ angelegt."
echo "  Beim ersten Signieren fragt macOS evtl. nach deinem Mac-Passwort – dort „Immer erlauben“ wählen."
