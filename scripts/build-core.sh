#!/usr/bin/env bash
#
# Builds netkitty-core from the sibling checkout and copies the artifacts into Vendor/.
#
#   scripts/build-core.sh            Build the commit recorded in CORE_COMMIT.
#   scripts/build-core.sh --update   Build what the sibling has at HEAD and record it.
#
# NETKITTY_CORE_DIR overrides the location of the checkout. The binary framework is never
# committed, so CORE_COMMIT is what makes a build reproducible.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE="${NETKITTY_CORE_DIR:-$ROOT/../netkitty-core}"
VENDOR="$ROOT/Vendor"
RECORD="$ROOT/CORE_COMMIT"

if [ ! -d "$CORE/.git" ]; then
  echo "No netkitty-core checkout at $CORE. Clone it next to this repository." >&2
  exit 1
fi

head="$(git -C "$CORE" rev-parse HEAD)"
if [ "${1:-}" = "--update" ]; then
  echo "$head" > "$RECORD"
fi

wanted="$(cat "$RECORD")"
if [ "$head" != "$wanted" ]; then
  echo "netkitty-core is at $head, but CORE_COMMIT says $wanted." >&2
  echo "Check out that commit, or pass --update to move to the current one." >&2
  exit 1
fi
if [ -n "$(git -C "$CORE" status --porcelain)" ]; then
  echo "netkitty-core has uncommitted changes, so this build would not be reproducible." >&2
  exit 1
fi

# Objects built for a newer macOS than the app's deployment target give linker warnings.
export MACOSX_DEPLOYMENT_TARGET=14.0
"$CORE/scripts/build-apple.sh"

rm -rf "$VENDOR"
mkdir -p "$VENDOR/swift"
cp -R "$CORE/build/apple/NetKittyCore.xcframework" "$VENDOR/"
cp "$CORE/build/apple/swift/netkitty_ffi.swift" "$VENDOR/swift/"
echo "Vendor/ now holds netkitty-core $wanted"
