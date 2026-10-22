#!/bin/bash
# Build build/Perch.app and sign it.
#
# macOS keys Accessibility / Input Monitoring / Screen Recording grants to the
# app's code signature. An ad-hoc signature normally changes on every build, which
# would make you re-grant permissions each time. So when no real identity is given
# we pin a *designated requirement* on the bundle identifier instead, which stays
# the same across rebuilds.
#
#   CODESIGN_IDENTITY="Apple Development: Name (TEAMID)" scripts/build-app.sh
#   scripts/make-dev-cert.sh   # one-off: create a local self-signed identity
#
# Debug builds: CONFIG=debug scripts/build-app.sh
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${CONFIG:-release}"
BUNDLE_ID="com.paulomalley.TrackballRemapper"
APP="build/Perch.app"

# UNIVERSAL=1 builds for Apple silicon and Intel together (used by package.sh).
ARCH_FLAGS=()
[ "${UNIVERSAL:-0}" = "1" ] && ARCH_FLAGS=(--arch arm64 --arch x86_64)

swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"}
BIN="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} --show-bin-path)/TrackballRemapper"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/TrackballRemapper"
# The `perch` command-line tool (automation: docs/perch-automation.md).
mkdir -p "$APP/Contents/Resources/bin"
cp "$(dirname "$BIN")/perch" "$APP/Contents/Resources/bin/perch"
cp Resources/Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
# ELECOM artwork for the settings window (personal use only; kept in the private repository).
for img in Resources/VendorArt/*.png; do
  [ -e "$img" ] && cp "$img" "$APP/Contents/Resources/"
done

# ELECOM's catalogue of the mice its own app supports (names, button counts, pin positions, pictures).
# Personal use only; kept in the private repository. Make it with scripts/extract-elecom-catalog.py.
if [ -f Resources/ElecomCatalog/catalog.json ]; then
  cp Resources/ElecomCatalog/catalog.json "$APP/Contents/Resources/elecom-catalog.json"
  for img in Resources/ElecomCatalog/*.png; do cp "$img" "$APP/Contents/Resources/"; done
fi

# Menu bar pictures (make them with scripts/make-icons.py).
for img in Resources/MenuBar/*.png; do
  [ -e "$img" ] && cp "$img" "$APP/Contents/Resources/"
done

# VIA keyboard definitions (key layouts and custom keycodes), by vendor and product ID.
for def in Resources/KeyboardDefs/*.json; do
  [ -e "$def" ] && cp "$def" "$APP/Contents/Resources/via-def-$(basename "$def")"
done

# Keyboard sound packs for Keystrokes (decoded from an installed Klack by scripts/import-klack-sounds.py; private repository only).
if [ -d Resources/KeyboardSounds ]; then
  rm -rf "$APP/Contents/Resources/KeyboardSounds"
  cp -R Resources/KeyboardSounds "$APP/Contents/Resources/KeyboardSounds"
fi

# Typefaces for the interface font choice (open licence; see Resources/Fonts/README.txt).
for font in Resources/Fonts/*.ttf; do
  [ -e "$font" ] && cp "$font" "$APP/Contents/Resources/"
done

# App icon: Icon Composer's layered format, compiled by actool into the Liquid Glass icon
# (Assets.car) plus a flat .icns for older consumers.
if [ -d Resources/AppIcon.icon ]; then
  ICON_OUT="$(mktemp -d)"
  xcrun actool Resources/AppIcon.icon --compile "$ICON_OUT" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon AppIcon \
    --output-partial-info-plist "$ICON_OUT/partial.plist" >/dev/null
  cp "$ICON_OUT/Assets.car" "$ICON_OUT/AppIcon.icns" "$APP/Contents/Resources/"
  rm -rf "$ICON_OUT"
fi

IDENTITY="${CODESIGN_IDENTITY:-}"
# The local self-signed identity from make-dev-cert.sh is used only when asked for (USE_DEV_CERT=1). Testing showed it does not stop
# macOS's Keychain asking again after each build (that needs an Apple Team ID), so there is no reason to switch to it silently.
if [ -z "$IDENTITY" ] && [ "${USE_DEV_CERT:-0}" = "1" ]; then
  if security find-identity -v -p codesigning | grep -q "TrackballRemapper Dev"; then
    IDENTITY="TrackballRemapper Dev"
  fi
fi

if [ -n "$IDENTITY" ]; then
  echo "Signing with identity: $IDENTITY"
  codesign --force --options runtime --sign "$IDENTITY" "$APP"
else
  echo "No signing identity found: ad-hoc signing with a pinned designated requirement"
  codesign --force --sign - -r="designated => identifier \"$BUNDLE_ID\"" "$APP"
fi

codesign --verify --verbose=1 "$APP" 2>&1 | tail -2
echo
codesign -d -r- "$APP" 2>&1 | grep -E "designated" || true
echo
echo "Built $APP"
