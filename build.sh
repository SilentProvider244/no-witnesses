#!/bin/sh
# Builds the mod into dist/no-witnesses.
set -e
cd "$(dirname "$0")"
RUSTFLAGS="--remap-path-prefix=$PWD=no-witnesses --remap-path-prefix=${CARGO_HOME:-$HOME/.cargo}=cargo --remap-path-prefix=${RUSTUP_HOME:-$HOME/.rustup}=rustup" cargo build --release --locked
rm -rf dist && mkdir -p dist/no-witnesses
cp -r "${CARGO_TARGET_DIR:-target}/release/libno_witnesses.so" mod.toml icon.svg scripts README.md LICENSE LICENSE-VISE.txt dist/no-witnesses/
echo "done: dist/no-witnesses"
