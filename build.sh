#!/bin/zsh
# Baut Pavi.app und installiert es nach ~/Applications.
# Gebaut wird außerhalb von iCloud-„Dokumente“, weil iCloud Dateiattribute anhängt, die die Code-Signatur stören.
set -euo pipefail

ROOT="${0:A:h}"
BUILD="$HOME/Library/Caches/pavi-build"
APP_STAGE="$BUILD/Pavi.app"
DEST="${PAVI_DEST:-$HOME/Applications}"
TESTING_PLUGINS="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"

cd "$ROOT"

if [[ "${1:-}" == "test" ]]; then
  # Swift-Testing-Makros liegen bei den Command Line Tools in einem eigenen Ordner.
  extra=()
  [[ -d "$TESTING_PLUGINS" ]] && extra=(-Xswiftc -plugin-path -Xswiftc "$TESTING_PLUGINS")
  exec swift test --scratch-path "$BUILD" "${extra[@]}"
fi

echo "▸ Kompiliere (Release) …"
swift build -c release --scratch-path "$BUILD" 2>&1 | grep -v "search path .* not found" || true
BIN="$(swift build -c release --scratch-path "$BUILD" --show-bin-path)/Pavi"
[[ -x "$BIN" ]] || { echo "Build fehlgeschlagen"; exit 1; }

echo "▸ Baue App-Bundle …"
rm -rf "$APP_STAGE"
mkdir -p "$APP_STAGE/Contents/MacOS" "$APP_STAGE/Contents/Resources"
cp "$BIN" "$APP_STAGE/Contents/MacOS/Pavi"
cp Resources/Info.plist "$APP_STAGE/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP_STAGE/Contents/Resources/AppIcon.icns"
# Avatar-Bilder (mit Draw Things erzeugt, siehe README)
[[ -d Resources/Avatar ]] && cp Resources/Avatar/*.png "$APP_STAGE/Contents/Resources/"
# Sprach-Helfer für die neuronalen Siri-Stimmen
cp Resources/pavi-voice.swift "$APP_STAGE/Contents/Resources/"
xattr -cr "$APP_STAGE"

# Feste Signatur (scripts/create-signing-cert.sh), damit Berechtigungen Neubauten überleben.
SIGN_HASH="$(security find-identity -p codesigning 2>/dev/null | awk '/"Pavi Local Signing"/ {print $2; exit}')"
if [[ -n "$SIGN_HASH" ]]; then
  echo "▸ Signiere mit „Pavi Local Signing“ …"
  codesign --force --sign "$SIGN_HASH" --identifier app.pavi.Pavi --timestamp=none "$APP_STAGE"
else
  echo "▸ Signiere (ad hoc) – Tipp: ./scripts/create-signing-cert.sh, damit Berechtigungen Neubauten überleben"
  codesign --force --sign - --identifier app.pavi.Pavi "$APP_STAGE"
fi

echo "▸ Installiere nach $DEST/Pavi.app …"
mkdir -p "$DEST"
pkill -x Pavi 2>/dev/null && sleep 0.5 || true
rm -rf "$DEST/Pavi.app"
ditto "$APP_STAGE" "$DEST/Pavi.app"
codesign --verify --strict "$DEST/Pavi.app" && echo "✓ Fertig: $DEST/Pavi.app"

if [[ "${1:-}" == "run" ]]; then
  open "$DEST/Pavi.app"
fi
