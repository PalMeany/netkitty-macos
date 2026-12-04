#!/usr/bin/env bash
# Copies the generated design tokens and terminal themes from the sibling netkitty-core
# checkout into NetKittyLogic/Design. Run it after scripts/build-core.sh moves CORE_COMMIT.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE="${NETKITTY_CORE_DIR:-$ROOT/../netkitty-core}"
SOURCE="$CORE/design/generated"
TARGET="$ROOT/NetKittyLogic/Design"

for file in Tokens.swift TerminalThemes.swift; do
  [ -f "$SOURCE/$file" ] || { echo "missing $SOURCE/$file: run node design/build.mjs in the core" >&2; exit 1; }
  cp "$SOURCE/$file" "$TARGET/$file"
done
echo "NetKittyLogic/Design now matches netkitty-core $(git -C "$CORE" rev-parse --short HEAD)"
