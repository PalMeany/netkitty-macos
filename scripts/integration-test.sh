#!/usr/bin/env bash
#
# Runs NetKittyIntegrationTests through the real FFI, against a real netkitty-server on a
# private PostgreSQL, core's SSH auth fixture and a private sshd started by the tests.
#
#   scripts/integration-test.sh [extra xcodebuild arguments]
#
# NETKITTY_BACKEND_DIR and NETKITTY_CORE_DIR override the sibling checkouts.
# NETKITTY_AUTH_FIXTURE points at a built auth_fixture, instead of running cargo in core.
# NETKITTY_DERIVED_DATA overrides where the build goes.
#
# Run-time data stays outside the checkout: a freshly built binary that reads from a
# protected folder such as ~/Desktop raises a macOS privacy prompt.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BACKEND="${NETKITTY_BACKEND_DIR:-$ROOT/../netkitty-backend}"
CORE="${NETKITTY_CORE_DIR:-$ROOT/../netkitty-core}"
PG_PORT=54332
SERVER_PORT=8792
WORK="$(mktemp -d)"
SERVER=""
FIXTURE=""

cleanup() {
  for pid in "$SERVER" "$FIXTURE"; do
    if [ -n "$pid" ]; then
      kill "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
    fi
  done
  (cd "$BACKEND" && NETKITTY_TEST_PG_PORT=$PG_PORT scripts/test-db.sh stop >/dev/null 2>&1) || true
  rm -rf "$WORK"
}
trap cleanup EXIT

(cd "$BACKEND" && cargo build --release --locked --quiet)

cd "$BACKEND"
export NETKITTY_TEST_PG_PORT=$PG_PORT
scripts/test-db.sh start >/dev/null
DATABASE_URL="$(scripts/test-db.sh socket-url)"
(
  export DATABASE_URL
  export NETKITTY_SERVER_SECRET=local-e2e-secret-0123456789abcdef0123
  export NETKITTY_BIND=127.0.0.1:$SERVER_PORT
  export NETKITTY_REGISTRATION=open
  for class in PRELOGIN LOGIN REGISTER RECOVER GENERAL; do
    export "NETKITTY_RATE_${class}_IP=0" "NETKITTY_RATE_${class}_ACCOUNT=0"
  done
  exec ./target/release/netkitty-server serve
) >"$WORK/server.log" 2>&1 &
SERVER=$!
for _ in $(seq 100); do
  curl -fsS "http://127.0.0.1:$SERVER_PORT/healthz" >/dev/null 2>&1 && break
  sleep 0.1
done
curl -fsS "http://127.0.0.1:$SERVER_PORT/healthz" >/dev/null

if [ -n "${NETKITTY_AUTH_FIXTURE:-}" ]; then
  fixture_binary="$NETKITTY_AUTH_FIXTURE"
else
  cargo build --quiet --manifest-path "$CORE/Cargo.toml" --package netkitty-ssh --example auth_fixture
  fixture_binary="$CORE/target/debug/examples/auth_fixture"
fi
cp "$fixture_binary" "$WORK/auth_fixture"
"$WORK/auth_fixture" >"$WORK/port" &
FIXTURE=$!
for _ in $(seq 100); do
  [ -s "$WORK/port" ] && break
  sleep 0.05
done

cd "$ROOT"
cp -R "$CORE/crates/netkitty-ssh/tests/fixtures" "$WORK/fixtures"

# The fixture prints its sign-in port, and after that a port that accepts and stays silent.
read -r auth_port silent_port <"$WORK/port"

# xcodebuild strips the TEST_RUNNER_ prefix and hands these to the test process.
#
# This scheme has its own derived data. A hosted test bundle is embedded in the app, so a
# scheme sharing the folder would find the other's stale bundle there and fail to sign.
TEST_RUNNER_NETKITTY_TEST_SERVER_URL="http://127.0.0.1:$SERVER_PORT" \
TEST_RUNNER_NETKITTY_TEST_AUTH_FIXTURE_PORT="$auth_port" \
TEST_RUNNER_NETKITTY_TEST_SILENT_PORT="${silent_port:-}" \
TEST_RUNNER_NETKITTY_TEST_SSHD=/usr/sbin/sshd \
TEST_RUNNER_NETKITTY_TEST_SSH_FIXTURES="$WORK/fixtures" \
  xcodebuild test -project NetKitty.xcodeproj -scheme NetKittyIntegration -configuration Debug \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "${NETKITTY_DERIVED_DATA:-$HOME/Library/Developer/Xcode/DerivedData/NetKitty-Integration}" \
    -skipPackagePluginValidation -skipMacroValidation "$@"
