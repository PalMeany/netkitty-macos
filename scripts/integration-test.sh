#!/usr/bin/env bash
#
# Runs NetKittyIntegrationTests through the real FFI, against a real netkitty-server on a
# private PostgreSQL, core's SSH auth fixture and a private sshd started by the tests. There is
# no app and no host, so nothing reaches the screen.
#
#   scripts/integration-test.sh [extra swift test arguments]
#
# NETKITTY_BACKEND_DIR and NETKITTY_CORE_DIR override the sibling checkouts.
# NETKITTY_SERVER_BINARY and NETKITTY_AUTH_FIXTURE point at built binaries, instead of running
# cargo in those checkouts. NETKITTY_BUILD_DIR overrides where the Swift build goes.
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

if [ -n "${NETKITTY_SERVER_BINARY:-}" ]; then
  server_binary="$NETKITTY_SERVER_BINARY"
else
  (cd "$BACKEND" && cargo build --release --locked --quiet)
  server_binary="$BACKEND/target/release/netkitty-server"
fi
cp "$server_binary" "$WORK/netkitty-server"

cd "$BACKEND"
export NETKITTY_TEST_PG_PORT=$PG_PORT
scripts/test-db.sh start >/dev/null
DATABASE_URL="$(scripts/test-db.sh socket-url)"
(
  export DATABASE_URL
  export NETKITTY_SERVER_SECRET=local-e2e-secret-0123456789abcdef0123
  export NETKITTY_BIND=127.0.0.1:$SERVER_PORT
  export NETKITTY_REGISTRATION=open
  export NETKITTY_MAX_CONCURRENT_REQUESTS_PER_ACCOUNT=0
  for class in PRELOGIN LOGIN REGISTER RECOVER GENERAL; do
    export "NETKITTY_RATE_${class}_IP=0" "NETKITTY_RATE_${class}_ACCOUNT=0"
  done
  for class in PRELOGIN LOGIN REGISTER RECOVER; do
    export "NETKITTY_RATE_${class}_EMAIL=0"
  done
  cd "$WORK"
  exec ./netkitty-server serve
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

# Whatever the tests write lands in $WORK and goes away with this script.
NETKITTY_TEST_TMP="$WORK" \
NETKITTY_TEST_SERVER_URL="http://127.0.0.1:$SERVER_PORT" \
NETKITTY_TEST_AUTH_FIXTURE_PORT="$auth_port" \
NETKITTY_TEST_SILENT_PORT="${silent_port:-}" \
NETKITTY_TEST_SSHD=/usr/sbin/sshd \
NETKITTY_TEST_SSH_FIXTURES="$WORK/fixtures" \
  swift test --package-path "$ROOT" --scratch-path "${NETKITTY_BUILD_DIR:-${TMPDIR:-/tmp}/netkitty-logic-build}" \
    --disable-swift-testing --filter 'NetKittyIntegrationTests\.' "$@"
