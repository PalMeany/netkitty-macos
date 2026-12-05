#!/usr/bin/env bash
#
# Runs NetKittyUITests against a private sshd on a loopback port.
#
#   scripts/ui-test.sh [extra xcodebuild arguments]
#
# ONLY RUN THIS ON A DEDICATED MACHINE OR A VM THAT NOBODY IS USING. NEVER RUN IT ON A
# DEVELOPER'S WORKING SESSION.
#
# XCUITest takes over the real mouse for as long as it runs, on whatever session is logged in.
# A click lands on whatever is on top at that moment, windows move, and focus goes to the app.
# This suite once raised macOS logout dialogs on a person's screen four times, overwrote their
# clipboard and recorded their desktop. The test no longer types, and it stays off the
# clipboard, with screen recording off. It is still not safe beside a person.
#
# It refuses to start unless NETKITTY_UI_TEST_DEDICATED_MACHINE has the exact value below.

set -euo pipefail

if [ "${NETKITTY_UI_TEST_DEDICATED_MACHINE:-}" != "nobody-is-using-this-machine" ]; then
  cat >&2 <<'MESSAGE'
Refusing to run. This takes over the real mouse and focus on the logged-in session.

Only run it on a dedicated machine or a VM nobody is using, never on a developer's working
session. On such a machine, set:

  NETKITTY_UI_TEST_DEDICATED_MACHINE=nobody-is-using-this-machine
MESSAGE
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE="${NETKITTY_CORE_DIR:-$ROOT/../netkitty-core}"
FIXTURES="$(cd "$CORE/crates/netkitty-ssh/tests/fixtures" && pwd)"
WORK="$(mktemp -d)"
SSHD=""

cleanup() {
  if [ -n "$SSHD" ]; then
    kill "$SSHD" 2>/dev/null || true
    wait "$SSHD" 2>/dev/null || true
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
# The sshd reads these as a private copy, and the app never sees the checkout at run time.
install -m 600 "$FIXTURES/host_a" "$WORK/host_key"
install -m 600 "$FIXTURES/id_ed25519.pub" "$WORK/authorized_keys"
install -m 600 "$FIXTURES/id_ed25519" "$WORK/client_key"
cat >"$WORK/sshd_config" <<CONFIG
Port $PORT
ListenAddress 127.0.0.1
HostKey $WORK/host_key
PidFile $WORK/sshd.pid
AuthorizedKeysFile $WORK/authorized_keys
StrictModes no
UsePAM no
PasswordAuthentication no
AllowTcpForwarding yes
Subsystem sftp /usr/libexec/sftp-server
CONFIG
/usr/sbin/sshd -D -e -f "$WORK/sshd_config" 2>"$WORK/sshd.log" &
SSHD=$!

# All test data goes in through this file, and the private key stays a file. Nothing is typed.
cat >"$WORK/seed.json" <<SEED
{
  "keyLabel": "Test key",
  "privateKeyPath": "$WORK/client_key",
  "identityLabel": "Me",
  "username": "$(id -un)",
  "hostLabel": "Private sshd",
  "address": "127.0.0.1",
  "port": $PORT,
  "firstCommand": "echo ui-\$((6*7))-marker\r"
}
SEED

# The same vault, with a quick-connect line in the omnibox, for the quick connect tests.
python3 - "$WORK/seed.json" "$WORK/quick-seed.json" "$WORK/client_key" "$PORT" "$(id -un)" <<'PY'
import json, sys
seed = json.load(open(sys.argv[1]))
seed["omnibox"] = f"ssh -i {sys.argv[3]} -p {sys.argv[4]} {sys.argv[5]}@127.0.0.1"
json.dump(seed, open(sys.argv[2], "w"))
PY

cd "$ROOT"
# The app reads the seed itself. No key or other secret passes through the environment.
TEST_RUNNER_NETKITTY_UI_SEED_FILE="$WORK/seed.json" \
TEST_RUNNER_NETKITTY_UI_QUICK_SEED_FILE="$WORK/quick-seed.json" \
TEST_RUNNER_NETKITTY_UI_PORT="$PORT" \
  xcodebuild test -project NetKitty.xcodeproj -scheme NetKittyUI -configuration Debug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "${NETKITTY_DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/NetKitty-UI}" \
    -collect-test-diagnostics never \
    -skipPackagePluginValidation -skipMacroValidation "$@"
