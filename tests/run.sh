#!/bin/sh
# Plays the rules through. LUAU is a Luau command line program.
set -e
cd "$(dirname "$0")"
f="$(mktemp -d)/all.luau"
cat world.luau ../scripts/no_witnesses.luau rules.luau > "$f"
"${LUAU:-luau}" "$f"
