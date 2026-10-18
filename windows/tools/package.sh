#!/bin/sh
# Build the Windows package: tests, self-contained publish, docs, helper scripts, zip.
# Usage: tools/package.sh [version]     Output: dist/Perch-Windows-<version>.zip
set -e
cd "$(dirname "$0")/.."
VERSION="${1:-0.1.0}"
dotnet test Perch.sln
rm -rf dist/stage && mkdir -p dist/stage/"Perch for Windows"
dotnet publish src/Perch.Windows -c Release -r win-x64 --self-contained true -p:Version="$VERSION" -o dist/stage/"Perch for Windows"
cp package/README.txt package/*.cmd dist/stage/"Perch for Windows"/
mkdir -p dist/stage/"Perch for Windows"/docs
for f in pointer logitech keyboards sync devices touchpad macros; do [ -f docs/$f.md ] && cp docs/$f.md dist/stage/"Perch for Windows"/docs/; done
if [ -f "$HOME/Library/Application Support/TrackballRemapper/config.json" ]; then
  cp "$HOME/Library/Application Support/TrackballRemapper/config.json" dist/stage/"Perch for Windows"/config.seed.json
fi
rm -f dist/Perch-Windows-"$VERSION".zip
( cd dist/stage && zip -qr ../Perch-Windows-"$VERSION".zip "Perch for Windows" )
shasum -a 256 dist/Perch-Windows-"$VERSION".zip
ls -la dist/Perch-Windows-"$VERSION".zip
