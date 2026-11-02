#!/usr/bin/env bash
#
# Runs NetKittyUITests against a private sshd on a loopback port.
#
#   scripts/ui-test.sh [screenshot folder] [extra xcodebuild arguments]
#
# This takes over the real mouse and keyboard, on whatever session is logged in, for as long
# as it runs. A click lands on whatever is on top at that moment, so it needs a Mac that
# nobody is using. It refuses to start unless NETKITTY_UI_TEST_TAKE_OVER_MAC=1 says so.

set -euo pipefail

if [ "${NETKITTY_UI_TEST_TAKE_OVER_MAC:-}" != "1" ]; then
  echo "This drives the real mouse and keyboard. Only run it on a Mac nobody is using." >&2
  echo "Set NETKITTY_UI_TEST_TAKE_OVER_MAC=1 to go ahead." >&2
  exit 2
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CORE="${NETKITTY_CORE_DIR:-$ROOT/../netkitty-core}"
FIXTURES="$(cd "$CORE/crates/netkitty-ssh/tests/fixtures" && pwd)"
SHOTS="${1:-}"
shift || true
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

cd "$ROOT"
if [ -n "$SHOTS" ]; then
  mkdir -p "$SHOTS"
fi
TEST_RUNNER_NETKITTY_UI_SSH_PORT="$PORT" \
TEST_RUNNER_NETKITTY_UI_SSH_KEY_TEXT="$(cat "$FIXTURES/id_ed25519")" \
TEST_RUNNER_NETKITTY_UI_SSH_USER="$(id -un)" \
TEST_RUNNER_NETKITTY_UI_SHOTS="$SHOTS" \
  xcodebuild test -project NetKitty.xcodeproj -scheme NetKittyUI -configuration Debug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "${NETKITTY_DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/NetKitty-UI}" \
    -skipPackagePluginValidation -skipMacroValidation "$@"
