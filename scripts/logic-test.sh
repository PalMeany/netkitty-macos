#!/usr/bin/env bash
#
# Runs NetKittyTests: the app's logic, with no app. There is no host, so no window, no Dock
# icon and no focus change, and it is safe on a Mac someone is using.
#
#   scripts/logic-test.sh [extra swift test arguments]
#
# NETKITTY_BUILD_DIR overrides where the build goes. It stays outside the checkout, because a
# freshly built binary that reads from a protected folder such as ~/Desktop raises a macOS
# privacy prompt.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD="${NETKITTY_BUILD_DIR:-${TMPDIR:-/tmp}/netkitty-logic-build}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if grep -rnE '^[[:space:]]*(@testable )?import (SwiftUI|AppKit|SwiftTerm)$' "$ROOT/NetKittyLogic"; then
  echo "NetKittyLogic must not import a UI framework: its tests run with no app." >&2
  exit 1
fi

# Whatever the tests write lands here and goes away with this script.
NETKITTY_TEST_TMP="$WORK" swift test --package-path "$ROOT" --scratch-path "$BUILD" \
  --disable-swift-testing --filter 'NetKittyTests\.' "$@"
