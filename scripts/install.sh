#!/bin/bash
# Build, then install to ~/Applications so "Open at login" points at a stable path.
# Permissions survive because they are keyed to the bundle identifier (see build-app.sh).
#
#   scripts/install.sh            install to ~/Applications and launch
#   DEST=/Applications scripts/install.sh   (needs write access to /Applications)
set -euo pipefail
cd "$(dirname "$0")/.."

DEST="${DEST:-$HOME/Applications}"
NAME="Perch.app"

scripts/build-app.sh
mkdir -p "$DEST"
pkill -x TrackballRemapper 2>/dev/null || true
sleep 0.5
rm -rf "$DEST/$NAME" "$DEST/TrackballRemapper.app"   # also the app's old name
cp -R "build/$NAME" "$DEST/$NAME"
echo "Installed $DEST/$NAME"
open "$DEST/$NAME"
