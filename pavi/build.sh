#!/bin/zsh
# Baut Pavi.app – Pavi gehört zu Agent Studio, es gibt keine eigene Pavi-App mehr in ~/Applications.
#   ./build.sh              bauen + für die Entwicklerversion von Agent Studio ablegen
#                           (~/Library/Application Support/com.agentstudio.app/Pavi/Pavi.app)
#   ./build.sh run          dasselbe + starten
#   ./build.sh test         Tests
#   ./build.sh bundle DIR   nur bauen, Pavi.app nach DIR legen (PAVI_UNIVERSAL=1: Apple Silicon und Intel)
#   ./build.sh agent-studio für `tauri build` (beforeBundleCommand in src-tauri/tauri.macos.conf.json): legt Pavi.app
#                           nach pavi/dist, von dort kommt es in die App (Contents/Helpers/Pavi.app). Mit
#                           PAVI_PREBUILT=1 und vorhandenem pavi/dist/Pavi.app wird nicht neu gebaut.
# Gebaut wird außerhalb von iCloud-„Dokumente“, weil iCloud Dateiattribute anhängt, die die Code-Signatur stören.
set -euo pipefail

ROOT="${0:A:h}"
BUILD="$HOME/Library/Caches/pavi-build"
APP_STAGE="$BUILD/Pavi.app"
DEST="${PAVI_DEST:-$HOME/Library/Application Support/com.agentstudio.app/Pavi}"
TESTING_PLUGINS="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"

cd "$ROOT"

if [[ "${1:-}" == "test" ]]; then
  # Swift-Testing-Makros liegen bei den Command Line Tools in einem eigenen Ordner.
  extra=()
  [[ -d "$TESTING_PLUGINS" ]] && extra=(-Xswiftc -plugin-path -Xswiftc "$TESTING_PLUGINS")
  exec swift test --scratch-path "$BUILD" "${extra[@]}"
fi

if [[ "${1:-}" == "agent-studio" ]]; then
  if [[ "${PAVI_PREBUILT:-}" == "1" && -d "$ROOT/dist/Pavi.app" ]]; then
    echo "✓ Pavi liegt schon in $ROOT/dist/Pavi.app"
    exit 0
  fi
  [[ "${TAURI_ENV_ARCH:-}" == "universal" ]] && export PAVI_UNIVERSAL=1
  set -- bundle "$ROOT/dist"
fi

arch=()
[[ "${PAVI_UNIVERSAL:-}" == "1" ]] && arch=(--arch arm64 --arch x86_64)
echo "▸ Kompiliere (Release) …"
swift build -c release --scratch-path "$BUILD" "${arch[@]}" 2>&1 | grep -v "search path .* not found" || true
BIN="$(swift build -c release --scratch-path "$BUILD" "${arch[@]}" --show-bin-path)/Pavi"
[[ -x "$BIN" ]] || { echo "Build fehlgeschlagen"; exit 1; }

echo "▸ Baue App-Bundle …"
rm -rf "$APP_STAGE"
mkdir -p "$APP_STAGE/Contents/MacOS" "$APP_STAGE/Contents/Resources"
cp "$BIN" "$APP_STAGE/Contents/MacOS/Pavi"
cp Resources/Info.plist "$APP_STAGE/Contents/Info.plist"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP_STAGE/Contents/Resources/AppIcon.icns"
# Sprach-Helfer für die neuronalen Siri-Stimmen
cp Resources/pavi-voice.swift "$APP_STAGE/Contents/Resources/"
# Mitgelieferte Plugins (z. B. Blender)
[[ -d Resources/Plugins ]] && cp -R Resources/Plugins "$APP_STAGE/Contents/Resources/"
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

if [[ "${1:-}" == "bundle" ]]; then
  OUT="${2:?Zielordner fehlt: ./build.sh bundle DIR}"
  mkdir -p "$OUT"
  rm -rf "$OUT/Pavi.app"
  ditto "$APP_STAGE" "$OUT/Pavi.app"
  echo "✓ Fertig: $OUT/Pavi.app"
  exit 0
fi

echo "▸ Lege Pavi in Agent Studio ab: $DEST/Pavi.app …"
mkdir -p "$DEST"
pkill -x Pavi 2>/dev/null && sleep 0.5 || true
rm -rf "$DEST/Pavi.app"
ditto "$APP_STAGE" "$DEST/Pavi.app"
codesign --verify --strict "$DEST/Pavi.app" && echo "✓ Fertig: $DEST/Pavi.app"

if [[ "${1:-}" == "run" ]]; then
  open "$DEST/Pavi.app"
fi
