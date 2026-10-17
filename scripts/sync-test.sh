#!/bin/bash
# Run one headless sync launch as a named test "Mac", against the local test server.
#
#   scripts/test-webdav-server.py 8765 /tmp/dav.log &        # the server (password: test-password)
#   scripts/sync-test.sh A                                    # first Mac creates the synced copy
#   scripts/sync-test.sh B PERCH_SYNC_CHOICE=merge            # a second Mac joins and merges
#   scripts/sync-test.sh B PERCH_SYNC_RESOLVE=theirs          # answer a conflict with the synced copy
#   scripts/sync-test.sh A PERCH_BACKUP_DIR=/tmp/bk PERCH_BACKUP_NOW=1        # a backup
#   scripts/sync-test.sh A PERCH_RESTORE_FILE=/tmp/bk/<file>.perch            # a restore (preview, then apply)
#
# Each "Mac" keeps its own state under $WORK/mac<NAME> (config.json plus the Perch data folder), so edit
# $WORK/mac<NAME>/config.json between runs to make that Mac change something. Quit the real Perch first.
# Uses the debug build: run `swift build` first. PERCH_SYNC_URL / _USER / _PASSWORD can be overridden.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="${WORK:-/tmp/perch-sync-test}"
NAME="${1:?usage: sync-test.sh <A|B|C> [ENV=VALUE ...]}"; shift
mkdir -p "$WORK/mac$NAME"
env PERCH_REGISTRY_DIR="$WORK/mac$NAME/reg" \
    PERCH_SYNC_URL="${PERCH_SYNC_URL:-http://127.0.0.1:8765/perch-sync}" PERCH_SYNC_USER="${PERCH_SYNC_USER:-paul}" \
    PERCH_SYNC_PASSWORD="${PERCH_SYNC_PASSWORD:-test-password}" "$@" \
  .build/debug/TrackballRemapper --sync-test --config-file "$WORK/mac$NAME/config.json" 2>&1 | grep -E "^SYNC-TEST"
