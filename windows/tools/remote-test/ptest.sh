#!/bin/bash
# Run a ptest command on the Windows test PC from the Mac, and copy any screenshot back.
#   ptest.sh <user@host> shot            -> prints the JSON and saves the picture to ~/Developer/perch-test-shots/
#   ptest.sh <user@host> uia-list Perch
# The key is ~/.ssh/perch_test_pc (made for this only). Keep PTEST_HOST=user@host in the environment to leave the first argument out.
set -euo pipefail
KEY="$HOME/.ssh/perch_test_pc"
if [[ "${1:-}" == *@* ]]; then HOST="$1"; shift; else HOST="${PTEST_HOST:?give user@host first, or set PTEST_HOST}"; fi
OPTS=(-i "$KEY" -o IdentitiesOnly=yes -o IdentityAgent=none -o BatchMode=yes -o ConnectTimeout=8 -o StrictHostKeyChecking=accept-new)
ARGS=""
# The remote shell is cmd.exe: double quotes group an argument and a quote inside it is written \"
for a in "$@"; do ARGS="$ARGS \"${a//\"/\\\"}\""; done
PRE=""; [[ -n "${PTEST_SHOTS:-}" ]] && PRE="set \"PTEST_SHOTS=${PTEST_SHOTS}\"&& "
OUT="$(ssh "${OPTS[@]}" "$HOST" "${PRE}powershell -NoProfile -ExecutionPolicy Bypass -File C:\\PerchTest\\ptest.ps1 $ARGS")"
echo "$OUT"
if [[ "${1:-}" == "shot" ]]; then
  REMOTE="$(echo "$OUT" | python3 -c 'import sys,json; print(json.load(sys.stdin).get("path",""))' 2>/dev/null || true)"
  if [[ -n "$REMOTE" ]]; then
    mkdir -p "$HOME/Developer/perch-test-shots"
    scp "${OPTS[@]}" "$HOST:${REMOTE//\\//}" "$HOME/Developer/perch-test-shots/$(basename "${REMOTE//\\//}")" >/dev/null
    echo "saved: $HOME/Developer/perch-test-shots/$(basename "${REMOTE//\\//}")"
  fi
fi
