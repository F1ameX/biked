#!/usr/bin/env bash
# Local backend for the iOS simulator, with a disposable database.
set -euo pipefail
cd "$(dirname "$0")/.."

for dependency in go initdb pg_ctl psql python3 openssl curl; do
    command -v "$dependency" >/dev/null || { echo "Не найдена команда: $dependency" >&2; exit 1; }
done
if lsof -nP -iTCP:8080 -sTCP:LISTEN >/dev/null 2>&1; then
    echo "Порт 8080 занят. Остановите предыдущий локальный сервер Biked." >&2
    exit 1
fi

runtime=$(mktemp -d "${TMPDIR:-/tmp}/biked-simulator.XXXXXX")
pids=()
cleanup() {
    for pid in "${pids[@]:-}"; do
        if [[ -n "$pid" ]]; then kill "$pid" 2>/dev/null || true; fi
    done
    pg_ctl -D "$runtime/db" -m fast stop >/dev/null 2>&1 || true
    rm -rf -- "$runtime"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

read -r db_port auth_port app_port <<< "$(python3 - <<'PY'
import socket
sockets = [socket.socket() for _ in range(3)]
for sock in sockets:
    sock.bind(("127.0.0.1", 0))
print(*(sock.getsockname()[1] for sock in sockets))
PY
)"
export DATABASE_URL="postgres://localhost:$db_port/postgres?sslmode=disable"
export AUTH_ADDR="127.0.0.1:$auth_port" APP_ADDR="127.0.0.1:$app_port" HTTP_LISTEN="127.0.0.1:8080"
export AUTH_LISTEN="$AUTH_ADDR" APP_LISTEN="$APP_ADDR" PUBLIC_URL="http://localhost:8080"
export MEDIA_ROOT="$runtime/media" MEDIA_SIGNING_KEY="$(openssl rand -hex 32)"

initdb --no-locale -E UTF8 -D "$runtime/db" >"$runtime/init.log"
pg_ctl -D "$runtime/db" -l "$runtime/db.log" -o "-h 127.0.0.1 -p $db_port -k '$runtime'" -w start
./database/migrate.sh >/dev/null
for service in auth app gateway; do
    go build -o "$runtime/$service" "./backend/$service"
    "$runtime/$service" >"$runtime/$service.log" 2>&1 &
    pids+=("$!")
done

for _ in {1..50}; do
    if curl -fsS --max-time 1 "$PUBLIC_URL/api/v1/openapi.json" -o /dev/null 2>/dev/null; then
        echo "Biked API готов: $PUBLIC_URL/api/v1"
        while kill -0 "${pids[0]}" "${pids[1]}" "${pids[2]}" 2>/dev/null; do sleep 1; done
        cat "$runtime/"{auth,app,gateway}.log >&2
        exit 1
    fi
    sleep .2
done
cat "$runtime/"{auth,app,gateway}.log >&2
exit 1
