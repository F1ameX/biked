#!/usr/bin/env bash
# Runs against a fresh database and local-only processes.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/biked-test.XXXXXX")
pids=()
cleanup() {
 for pid in "${pids[@]:-}"; do if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi; done
 pg_ctl -D "$work/db" -m fast stop >/dev/null 2>&1 || true
 if [[ "${KEEP_TEST_FILES:-0}" == 1 ]]; then echo "$work"; else rm -rf "$work"; fi
}
trap cleanup EXIT
ports=$(python3 - <<'PY'
import socket
sockets=[socket.socket() for _ in range(4)]
for s in sockets: s.bind(('127.0.0.1',0))
print(*(s.getsockname()[1] for s in sockets))
PY
)
read -r dbport authport appport httpport <<< "$ports"
export DATABASE_URL="postgres://localhost:$dbport/postgres?sslmode=disable"
export AUTH_ADDR="127.0.0.1:$authport" APP_ADDR="127.0.0.1:$appport" HTTP_LISTEN="127.0.0.1:$httpport"
export AUTH_LISTEN="$AUTH_ADDR" APP_LISTEN="$APP_ADDR" PUBLIC_URL="http://$HTTP_LISTEN"
export MEDIA_ROOT="$work/media" MEDIA_SIGNING_KEY="$(openssl rand -hex 32)"
initdb --no-locale -E UTF8 -D "$work/db" > "$work/init.log"
pg_ctl -D "$work/db" -l "$work/db.log" -o "-h 127.0.0.1 -p $dbport -k '$work'" -w start
for migration in database/migrations/*.sql; do psql -X -v ON_ERROR_STOP=1 "$DATABASE_URL" -f "$migration" >/dev/null; done
for svc in auth app gateway; do go build -o "$work/$svc" "./backend/$svc"; "$work/$svc" >"$work/$svc.log" 2>&1 & pids+=("$!"); done
for _ in {1..50}; do if curl -fsS "$PUBLIC_URL/api/v1/openapi.json" -o /dev/null 2>/dev/null; then break; fi; sleep .1; done
python3 scripts/integration.py || { cat "$work/app.log" "$work/gateway.log"; exit 1; }
