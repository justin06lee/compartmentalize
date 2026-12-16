#!/usr/bin/env bash
# The app's cloud boards end to end, on this Mac only: a throwaway Postgres,
# the website built and started against it, a subscribed test account, and
# the app's self-test (cloud part) pointed at it. Everything is stopped and
# deleted afterwards. Run from the repo root: make cloudtest
set -euo pipefail

PG_BIN=${PG_BIN:-/opt/homebrew/opt/postgresql@17/bin}
PORT_DB=54329
PORT_WEB=3917
DIR=$(mktemp -d /tmp/cmp-cloudtest.XXXXXX)
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8
WEB_PID=

cleanup() {
	echo "cloudtest: stopping the server and database"
	[ -n "$WEB_PID" ] && kill "$WEB_PID" 2>/dev/null || true
	"$PG_BIN/pg_ctl" -D "$DIR/pg" -m immediate stop >/dev/null 2>&1 || true
	rm -rf "$DIR"
}
trap cleanup EXIT

echo "cloudtest: [1/5] starting a throwaway Postgres on port $PORT_DB"
"$PG_BIN/initdb" -D "$DIR/pg" -U postgres --auth=trust >/dev/null
"$PG_BIN/pg_ctl" -D "$DIR/pg" -o "-p $PORT_DB -k $DIR" -l "$DIR/pg.log" start >/dev/null
"$PG_BIN/createdb" -h "$DIR" -p $PORT_DB -U postgres compartmentalize
PSQL=("$PG_BIN/psql" -h "$DIR" -p $PORT_DB -U postgres -d compartmentalize -v ON_ERROR_STOP=1 -qtA)
"${PSQL[@]}" -f "$ROOT/web/db/schema.sql" >/dev/null

echo "cloudtest: [2/5] building the website"
(cd "$ROOT/web" && bun run build 2>&1 | sed -u 's/^/  web: /' | grep -E --line-buffered "error|Error|✓ Compiled|Route" || true)

echo "cloudtest: [3/5] starting it on port $PORT_WEB"
(cd "$ROOT/web" && DATABASE_URL="postgres://postgres@localhost:$PORT_DB/compartmentalize" APP_URL="http://localhost:$PORT_WEB" \
	PORT=$PORT_WEB exec bun run start >"$DIR/web.log" 2>&1) &
WEB_PID=$!
for i in $(seq 1 60); do
	curl -sf "http://localhost:$PORT_WEB/api/me" >/dev/null 2>&1 && break
	sleep 0.5
done
curl -sf "http://localhost:$PORT_WEB/api/me" >/dev/null || { echo "cloudtest: the server didn't start"; cat "$DIR/web.log"; exit 1; }

echo "cloudtest: [4/5] making a subscribed test account"
TOKEN=$(openssl rand -base64 32 | tr '+/' '-_' | tr -d '=')
HASH=$(printf %s "$TOKEN" | shasum -a 256 | cut -d' ' -f1)
"${PSQL[@]}" -c "insert into users (email, plan, sub_status, sub_period_end) values ('cloudtest@example.com', 'monthly', 'active', now() + interval '30 days');
	insert into sessions (token_hash, user_id, kind, device) select '$HASH', id, 'app', 'cloudtest' from users;" >/dev/null

echo "cloudtest: [5/5] running the app's cloud self-test"
cd "$ROOT"
SELFTEST_ONLY=cloud SELFTEST_SYNC_SERVER="http://localhost:$PORT_WEB" SELFTEST_SYNC_TOKEN="$TOKEN" make --no-print-directory selftest
echo "cloudtest: passed"
