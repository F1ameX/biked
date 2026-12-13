#!/usr/bin/env bash
# Local backend for the iOS simulator, with a disposable database.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v pg_ctl >/dev/null && command -v brew >/dev/null; then
    export PATH="$(brew --prefix postgresql@17)/bin:$PATH"
fi

for dependency in go initdb pg_ctl psql python3 openssl curl; do
    command -v "$dependency" >/dev/null || { echo "Не найдена команда: $dependency" >&2; exit 1; }
done
http_port="${BIKED_LOCAL_PORT:-8080}"
if [[ ! "$http_port" =~ ^[0-9]{1,5}$ ]] || (( 10#$http_port < 1024 || 10#$http_port > 65535 )); then
    echo "BIKED_LOCAL_PORT должен быть в диапазоне 1024–65535." >&2
    exit 1
fi
if lsof -nP -iTCP:"$http_port" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "Порт $http_port занят. Остановите предыдущий локальный сервер Biked." >&2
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

read -r db_port auth_port app_port ml_port llm_port <<< "$(python3 - <<'PYPORTS'
import socket
sockets = [socket.socket() for _ in range(5)]
for sock in sockets:
    sock.bind(("127.0.0.1", 0))
print(*(sock.getsockname()[1] for sock in sockets))
PYPORTS
)"
export DATABASE_URL="postgres://localhost:$db_port/postgres?sslmode=disable"
export AUTH_ADDR="127.0.0.1:$auth_port" APP_ADDR="127.0.0.1:$app_port" HTTP_LISTEN="127.0.0.1:$http_port"
export AUTH_LISTEN="$AUTH_ADDR" APP_LISTEN="$APP_ADDR" PUBLIC_URL="http://localhost:$http_port"
export MEDIA_ROOT="$runtime/media" MEDIA_SIGNING_KEY="$(openssl rand -hex 32)"

fit_python="${BIKED_FIT_PYTHON:-$PWD/.ml-models/venv/bin/python}"
pose_model="$PWD/.ml-models/yolo11n-pose.pt"
llm_model="$PWD/.ml-models/qwen3-4b-instruct-q4_k_m.gguf"
if [[ ! -x "$fit_python" || ! -s "$pose_model" || ! -s "$llm_model" ]] ||
    ! command -v llama-server >/dev/null; then
    echo "Подготавливаем байкфит для локального запуска."
    make fit-setup
fi
export ML_LISTEN="127.0.0.1:$ml_port" ML_ADDR="127.0.0.1:$ml_port"
export FIT_LLM_URL="http://127.0.0.1:$llm_port" POSE_WEIGHTS="$pose_model"
export YOLO_CONFIG_DIR="$runtime/ultralytics" MPLCONFIGDIR="$runtime/matplotlib"
mkdir -p "$MEDIA_ROOT" "$YOLO_CONFIG_DIR" "$MPLCONFIGDIR"
llama-server -m "$llm_model" -a biked-fit --host 127.0.0.1 --port "$llm_port" \
    -c 2048 -np 1 >"$runtime/llm.log" 2>&1 &
pids+=("$!")
"$fit_python" ml/bikefitting/server.py >"$runtime/ml.log" 2>&1 &
pids+=("$!")
for _ in {1..90}; do
    if curl -fsS --max-time 1 "$FIT_LLM_URL/health" -o /dev/null 2>/dev/null; then break; fi
    if ! kill -0 "${pids[@]}" 2>/dev/null; then cat "$runtime/"{llm,ml}.log >&2; exit 1; fi
    sleep 1
done
curl -fsS --max-time 2 "$FIT_LLM_URL/health" -o /dev/null || { cat "$runtime/llm.log" >&2; exit 1; }
"$fit_python" - "$ML_ADDR" <<'PYREADY' || { cat "$runtime/ml.log" >&2; exit 1; }
import sys
import grpc

with grpc.insecure_channel(sys.argv[1]) as channel:
    grpc.channel_ready_future(channel).result(timeout=10)
PYREADY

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
        if [[ "${BIKED_LOCAL_DEMO:-1}" != 0 ]]; then
            BIKED_DEMO_DATABASE_URL="$DATABASE_URL" python3 scripts/demo.py --existing --api-url "$PUBLIC_URL/api/v1"
        fi
        echo "Biked API готов: $PUBLIC_URL/api/v1"
        echo "Байкфит: YOLO и локальная Qwen готовы. Логи: $runtime"
        while kill -0 "${pids[@]}" 2>/dev/null; do sleep 1; done
        cat "$runtime/"*.log >&2
        exit 1
    fi
    sleep .2
done
cat "$runtime/"{auth,app,gateway}.log >&2
exit 1
