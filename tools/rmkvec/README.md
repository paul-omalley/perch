# rmkvec: golden bytes for RMK key actions

A small Rust program that prints the postcard encoding of RMK `KeyAction` values, using the public `rmk-types` crate (Ergohaven's fork, MIT or Apache-2.0, https://github.com/ergohaven/rmk, the revision Entropy pins: `99cdcd542600eb1a439675455997fe7cf3928600`).

To regenerate, clone that revision and run `tools/rmkvec/regen.sh <checkout>` (the folder that holds `rmk-types`). It does three things:

1. `gen_tables.py` reads the enums of `rmk-types` and writes `src/tables.rs` (for the Rust program) and `Sources/RemapperCore/RMKTables.swift` (the key names for the Swift codec). Postcard writes an enum as its position in the declaration, not its number, so the tables keep declaration order.
2. `cargo run` prints one line per case (`name<TAB>hex`). `Cargo.toml` names a placeholder, `RMK_TYPES_PATH`, which the script replaces in a temporary copy.
3. The output is `docs/fixtures/rmk/keyaction-golden.tsv`, the file the Swift and C# codecs are tested against. The first twelve lines are the original cases and stay first.

Add cases to `src/main.rs` to get more vectors. Nothing here talks to a keyboard.
