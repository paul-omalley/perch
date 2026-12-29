#!/bin/sh
# Build the Windows package: tests, self-contained publish, docs, helper scripts, zip.
# Usage: tools/package.sh [version]     Output: dist/Perch-Windows-<version>.zip
set -e
cd "$(dirname "$0")/.."
VERSION="${1:-2.37.1}"
dotnet test Perch.sln
rm -rf dist/stage && mkdir -p dist/stage/"Perch for Windows"
dotnet publish src/Perch.Windows -c Release -r win-x64 --self-contained true -p:Version="$VERSION" -o dist/stage/"Perch for Windows"
# The perch command-line tool: a small trimmed single file (about 14 MB) in a cli folder inside the install folder. It must NOT sit beside
# Perch.exe: Windows file names are not case sensitive, so perch.exe would replace Perch.exe.
rm -rf dist/cli
dotnet publish src/Perch.Cli -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:PublishTrimmed=true -p:TrimmerSingleWarn=true -p:Version="$VERSION" -o dist/cli
mkdir -p dist/stage/"Perch for Windows"/cli
cp dist/cli/perch.exe dist/stage/"Perch for Windows"/cli/perch.exe
cp package/README.txt package/*.cmd dist/stage/"Perch for Windows"/
mkdir -p dist/stage/"Perch for Windows"/docs
for f in pointer logitech keyboards sync devices touchpad macros automation; do [ -f docs/$f.md ] && cp docs/$f.md dist/stage/"Perch for Windows"/docs/; done
if [ -z "${PERCH_CLEAN:-}" ] && [ -f "$HOME/Library/Application Support/TrackballRemapper/config.json" ]; then
  cp "$HOME/Library/Application Support/TrackballRemapper/config.json" dist/stage/"Perch for Windows"/config.seed.json
fi
# PERCH_CLEAN=1: a build for someone else (or a fresh PC): no personal config seed, no personal server address in the bundled docs.
if [ -n "${PERCH_CLEAN:-}" ]; then
  rm -f dist/stage/"Perch for Windows"/config.seed.json
  find dist/stage/"Perch for Windows"/docs -name "*.md" -exec sed -i.bak -e "s#https://sync.omalley.biz/perch-sync#https://your-server.example/perch-sync#g" -e "s#sync.omalley.biz#your-server.example#g" -e "s#user paul#your user#g" {} \; -exec rm -f {}.bak \;
fi
rm -f dist/Perch-Windows-"$VERSION".zip
( cd dist/stage && zip -qr ../Perch-Windows-"$VERSION".zip "Perch for Windows" )
shasum -a 256 dist/Perch-Windows-"$VERSION".zip
ls -la dist/Perch-Windows-"$VERSION".zip

# ---- optional: a Setup.exe installer (needs the Velopack CLI: dotnet tool install vpk --tool-path <dir>, then put <dir> on PATH or set VPK)
VPK="${VPK:-$(command -v vpk || true)}"
if [ -n "$VPK" ]; then
  rm -rf dist/installer && mkdir -p dist/installer
  "$VPK" '[win]' pack --runtime win-x64 --packId Perch --packVersion "$VERSION" --packTitle "Perch" --packAuthors "Paul O'Malley" \
    --packDir dist/stage/"Perch for Windows" --mainExe Perch.exe --icon src/Perch.Windows/Assets/Perch.ico \
    --shortcuts StartMenuRoot,Desktop --outputDir dist/installer
  cp dist/installer/*Setup.exe dist/Perch-Windows-"$VERSION"-Setup.exe
  # What Check for Updates reads: attach both, names unchanged, to the v$VERSION-windows release. Releases are public, so
  # these are only produced for a clean build (no personal config or server address in them).
  rm -f dist/releases.win.json dist/*-full.nupkg
  if [ -n "${PERCH_CLEAN:-}" ]; then
    cp dist/installer/releases.win.json dist/installer/*-full.nupkg dist/
  else
    echo "(not a PERCH_CLEAN=1 build: no update files to publish)"
  fi
  shasum -a 256 dist/Perch-Windows-"$VERSION"-Setup.exe
  ls -la dist/Perch-Windows-"$VERSION"-Setup.exe
else
  echo "(no Velopack CLI found: skipped the Setup.exe installer)"
fi
