#!/bin/sh
# Regenerates docs/fixtures/rmk/keyaction-golden.tsv and Sources/RemapperCore/RMKTables.swift from a checkout of Ergohaven's RMK fork.
# usage: tools/rmkvec/regen.sh /path/to/rmk/checkout        (the folder that holds rmk-types)
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
rmk=$(cd "$1" && pwd)
work=$(mktemp -d)
cp -R "$here/src" "$here/Cargo.toml" "$work/"
sed -i '' "s|RMK_TYPES_PATH|$rmk/rmk-types|" "$work/Cargo.toml"
python3 -I "$here/gen_tables.py" "$rmk/rmk-types/src" "$work/src/tables.rs" "$root/Sources/RemapperCore/RMKTables.swift"
cp "$work/src/tables.rs" "$here/src/tables.rs"
(cd "$work" && cargo run --quiet) > "$root/docs/fixtures/rmk/keyaction-golden.tsv"
wc -l "$root/docs/fixtures/rmk/keyaction-golden.tsv"
