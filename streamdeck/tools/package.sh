#!/bin/sh
# Makes dist/Perch.streamDeckPlugin: the plugin folder (with the Stream Deck SDK it needs) zipped, which Stream Deck installs when you
# double-click it. Needs node and npm and a network connection for the one-off install of the SDK. The Elgato command-line tool is not needed.
set -e
cd "$(dirname "$0")/.."
node tools/build.js
rm -rf dist
mkdir -p dist/stage
cp -R com.paulomalley.perch.sdPlugin dist/stage/
rm -rf dist/stage/com.paulomalley.perch.sdPlugin/node_modules dist/stage/com.paulomalley.perch.sdPlugin/logs
(cd dist/stage/com.paulomalley.perch.sdPlugin && npm install --omit=dev --no-audit --no-fund --loglevel=error)
# a .streamDeckPlugin is the .sdPlugin folder, zipped, with the folder at the top
(cd dist/stage && zip -qr -X ../Perch.streamDeckPlugin com.paulomalley.perch.sdPlugin -x "*.DS_Store" -x "*/node_modules/.package-lock.json")
rm -rf dist/stage
unzip -l dist/Perch.streamDeckPlugin | tail -1
echo "Made dist/Perch.streamDeckPlugin"
