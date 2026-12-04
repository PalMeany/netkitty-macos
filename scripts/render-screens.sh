#!/usr/bin/env bash
# Renders the main screens to PNG with fake data, with no window and nothing on screen:
# a way to look at the UI on a Mac that is in use. AppKit-backed controls (text fields,
# menus, pickers) come out as yellow placeholders; that is ImageRenderer, not a bug.
#
#   scripts/render-screens.sh [output-dir]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${1:-$ROOT/build-screens}"
WORK="${NETKITTY_RENDER_DIR:-${TMPDIR:-/tmp}/netkitty-render-screens}"

rm -rf "$WORK/Sources"
mkdir -p "$WORK/Sources/Snap/app" "$WORK/Vendor"
ln -sfn "$ROOT/Vendor/NetKittyCore.xcframework" "$WORK/Vendor/NetKittyCore.xcframework"
ln -sfn "$ROOT/NetKittyLogic" "$WORK/Sources/Snap/logic"
ln -sfn "$ROOT/Vendor/swift/netkitty_ffi.swift" "$WORK/Sources/Snap/netkitty_ffi.swift"
cp "$ROOT/tools/render-screens/Snap.swift" "$WORK/Sources/Snap/Snap.swift"
cp "$ROOT/tools/render-screens/Package.swift.template" "$WORK/Package.swift"
(cd "$ROOT" && find NetKitty -name '*.swift' ! -name NetKittyApp.swift) | while read -r file; do
  ln -sfn "$ROOT/$file" "$WORK/Sources/Snap/app/$(echo "$file" | tr / _)"
done
swift build --package-path "$WORK" -q
"$WORK/.build/debug/Snap" "$OUT"
