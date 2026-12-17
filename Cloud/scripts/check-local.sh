#!/bin/bash
# Run from Cloud using the pinned local Wrangler. No live database access.
set -euo pipefail
export WRANGLER_SEND_METRICS=false
mkdir -p ../.build
temp="$(mktemp -d ../.build/workers-test.XXXXXX)"
export MIRASCOPE_FIXTURE_DIR="$temp"
worker=node_modules/.bin/wrangler
node scripts/fixtures.mjs
"$worker" d1 migrations apply DB --local --persist-to "$temp/state" > "$temp/migrate.log" 2>&1
"$worker" d1 execute DB --local --file "$temp/sessions.sql" --persist-to "$temp/state" > "$temp/seed.log" 2>&1
port=8796
"$worker" dev --local --port "$port" --persist-to "$temp/state" > "$temp/worker.log" 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || true' EXIT
export MIRASCOPE_TEST_PORT="$port"
for i in {1..90}; do
  if curl --silent --fail "http://127.0.0.1:$port/health" >/dev/null; then
    node --test test/*.mjs
    exit $?
  fi
  if ! kill -0 "$server" 2>/dev/null; then break; fi
  sleep 0.3
done
tail -20 "$temp/worker.log"
exit 1
