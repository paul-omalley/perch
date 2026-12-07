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

# Apple Shortcuts actions are App Intents. Xcode's build extracts their metadata (Metadata.appintents) in two steps: the compiler writes out the
# constant values of every AppIntent type, then `appintentsmetadataprocessor` reads them. SwiftPM does neither, so both are done here by hand.
# PERCH_APP_INTENTS=0 skips it (the app then has no Shortcuts actions); it is also skipped, with a note, when Xcode's tool is not installed.
INTENTS_TOOL=""
if [ "${PERCH_APP_INTENTS:-1}" = "1" ]; then INTENTS_TOOL="$(xcrun --find appintentsmetadataprocessor 2>/dev/null || true)"; fi
INTENT_FLAGS=()
if [ -n "$INTENTS_TOOL" ]; then
  INTENTS_WORK="$(mktemp -d)"
  cat > "$INTENTS_WORK/protocols.json" <<'JSON'
["AnyResolverProviding","AppEntity","AppEnum","AppExtension","AppIntent","AppIntentsPackage","AppShortcutProviding","AppShortcutsProvider","AppUnionValue","AppUnionValueCasesProviding","DynamicOptionsProvider","EntityQuery","ExtensionPointDefining","IntentValueQuery","Resolver","TransientEntity","_AssistantIntentsProvider","_GenerativeFunctionExtractable","_IntentValueRepresentable"]
JSON
  INTENT_FLAGS=(-Xswiftc -emit-const-values -Xswiftc -const-gather-protocols-list -Xswiftc "$INTENTS_WORK/protocols.json")
fi

swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} ${INTENT_FLAGS[@]+"${INTENT_FLAGS[@]}"}
BIN="$(swift build -c "$CONFIG" ${ARCH_FLAGS[@]+"${ARCH_FLAGS[@]}"} ${INTENT_FLAGS[@]+"${INTENT_FLAGS[@]}"} --show-bin-path)/TrackballRemapper"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/TrackballRemapper"
# The `perch` command-line tool (automation: docs/perch-automation.md).
mkdir -p "$APP/Contents/Resources/bin"
cp "$(dirname "$BIN")/perch" "$APP/Contents/Resources/bin/perch"
# The API v2 JSON Schemas, served by GET /v2/schema/{name} (docs/cli-api-v2.md).
mkdir -p "$APP/Contents/Resources/schemas"
cp docs/schemas/*.schema.json "$APP/Contents/Resources/schemas/"
cp Resources/Info.plist "$APP/Contents/Info.plist"
mkdir -p "$APP/Contents/Resources"
# SwiftPM resource bundles from the build products (WhisperKit 1.1.1 and its ArgmaxCore have none today, so this copies nothing).
# Caution for a future dependency that adds one: SwiftPM's generated `Bundle.module` looks next to the app (Perch.app/<name>.bundle,
# where codesign refuses unsealed content) and then in the build folder, not in Contents/Resources, so such a package must find its
# bundle through Bundle.main's resource URL or it will only work on the Mac that built it.
for bundle in "$(dirname "$BIN")"/*.bundle; do
  [ -d "$bundle" ] && cp -R "$bundle" "$APP/Contents/Resources/"
done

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
for font in Resources/Fonts/*.ttf Resources/Fonts/*.otf; do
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

# App Intents metadata (see above), into Resources before signing so the signature covers it.
if [ -n "$INTENTS_TOOL" ]; then
  if [ "${UNIVERSAL:-0}" = "1" ]; then ARCHS=(arm64 x86_64); else ARCHS=("$(uname -m)"); fi
  BUILD_DIR="Release"; [ "$CONFIG" = "debug" ] && BUILD_DIR="Debug"
  : > "$INTENTS_WORK/none.txt"
  TRIPLES=(); SOURCE_LISTS=(); CONST_LISTS=()
  for arch in "${ARCHS[@]}"; do
    OBJ=".build/out/Intermediates.noindex/TrackballRemapper.build/$BUILD_DIR/TrackballRemapper-p.build/Objects-normal/$arch"
    if [ -f "$OBJ/TrackballRemapper.SwiftFileList" ]; then
      ls "$PWD/$OBJ"/*.swiftconstvalues > "$INTENTS_WORK/consts-$arch.txt" 2>/dev/null || true
      TRIPLES+=(--target-triple "$arch-apple-macos26.0")
      SOURCE_LISTS+=(--source-file-list "$PWD/$OBJ/TrackballRemapper.SwiftFileList")
      CONST_LISTS+=(--swift-const-vals-list "$INTENTS_WORK/consts-$arch.txt")
    fi
  done
  if [ ${#TRIPLES[@]} -gt 0 ] && "$INTENTS_TOOL" \
      --toolchain-dir "$(dirname "$(dirname "$(dirname "$INTENTS_TOOL")")")" --module-name TrackballRemapper --sdk-root "$(xcrun --show-sdk-path)" \
      --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" --platform-family macOS --deployment-target 26.0 \
      --bundle-identifier "$BUNDLE_ID" --output "$APP/Contents/Resources" "${TRIPLES[@]}" --binary-file "$BIN" \
      --stringsdata-file "$INTENTS_WORK/ExtractedAppShortcutsMetadata.stringsdata" "${SOURCE_LISTS[@]}" \
      --metadata-file-list "$INTENTS_WORK/none.txt" --static-metadata-file-list "$INTENTS_WORK/none.txt" "${CONST_LISTS[@]}" \
      --compile-time-extraction --deployment-aware-processing --no-app-shortcuts-localization >/dev/null 2>&1 \
      && [ -d "$APP/Contents/Resources/Metadata.appintents" ]; then
    echo "Shortcuts actions: Metadata.appintents written"
  else
    echo "Note: the Shortcuts actions could not be built (no Metadata.appintents); the app works without them."
  fi
  rm -rf "$INTENTS_WORK"
else
  echo "Note: Xcode's appintentsmetadataprocessor was not found (or PERCH_APP_INTENTS=0): no Shortcuts actions in this build."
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
  # The hardened runtime blocks the microphone unless the app is entitled to it (Voice mode); see scripts/Perch.entitlements.
  echo "Signing with identity: $IDENTITY (hardened runtime, scripts/Perch.entitlements)"
  codesign --force --options runtime --entitlements scripts/Perch.entitlements --sign "$IDENTITY" "$APP"
else
  # Ad hoc: no hardened runtime, so no entitlements are needed (the microphone works after the usual permission prompt).
  echo "No signing identity found: ad-hoc signing with a pinned designated requirement"
  codesign --force --sign - -r="designated => identifier \"$BUNDLE_ID\"" "$APP"
fi

codesign --verify --verbose=1 "$APP" 2>&1 | tail -2
echo
codesign -d -r- "$APP" 2>&1 | grep -E "designated" || true
echo
echo "Built $APP"
