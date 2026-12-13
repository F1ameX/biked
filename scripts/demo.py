"""Start an isolated Biked demo and load its SQL and media fixtures."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from uuid import UUID


ROOT = Path(__file__).resolve().parents[1]
PASSWORD = "Biked-Demo-2026!"
ASSETS = (
    ("F1amex", "avatar", "F1amex", "F1amex.jpg"),
    ("art9440", "avatar", "art9440", "art9440.jpg"),
    ("shivachan", "avatar", "shivachan", "shivachan.jpg"),
    ("melnikv", "avatar", "melnikv", "melnikv.jpg"),
    ("chpsdsh", "avatar", "chpsdsh", "chpsdsh.png"),
    ("F1amex", "post", "post:sunset", "embankment.jpg"),
    ("F1amex", "chat", "message:photo", "embankment.jpg"),
    ("melnikv", "listing", "listing:helmet", "helmet.jpg"),
)
# SQL identifiers and selectors are constant. All interpolated values are parsed UUIDs.
ATTACHMENTS = {
    "avatar": ("profiles", "id", "avatar_id", "avatar_id = '{photo}'"),
    "post": ("posts", "author_id", "photos[1]", "photos = ARRAY['{photo}'::uuid]"),
    "chat": ("messages", "sender_id", "photo_id",
             "photo_id = '{photo}', payload = payload || jsonb_build_object('photo_id', '{photo}'::uuid)"),
    "listing": ("listings", "seller_id", "photos[1]", "photos = ARRAY['{photo}'::uuid]"),
}


def identifier(key):
    return UUID(hashlib.md5(f"biked-demo-v1:{key}".encode(), usedforsecurity=False).hexdigest())


def request(method, url, *, token=None, data=None, headers=None, status=200):
    headers = dict(headers or {})
    if token:
        headers["Authorization"] = f"Bearer {token}"
    with urlopen(Request(url, data=data, method=method, headers=headers), timeout=30) as response:
        if response.status != status:
            raise RuntimeError(f"{method}: ожидался HTTP {status}, получен {response.status}")
        return response.read()


class API:
    def __init__(self, base):
        self.base = base.rstrip("/")

    def call(self, method, path, *, token=None, body=None, status=200):
        data = json.dumps(body).encode() if body is not None else None
        raw = request(method, self.base + path, token=token, data=data,
                      headers={"Content-Type": "application/json"}, status=status)
        return json.loads(raw) if raw else None

    def login(self, login):
        for attempt in range(10):
            try:
                return self.call("POST", "/auth/sessions", status=201,
                                 body={"login": login, "password": PASSWORD})
            except HTTPError as error:
                if error.code != 503 or attempt == 9:
                    raise
                error.close()
                time.sleep(1)

    def upload(self, token, purpose, mime, content):
        ticket = self.call("POST", "/uploads", token=token, status=201, body={
            "purpose": purpose, "content_type": mime, "size_bytes": len(content),
        })
        photo = UUID(ticket["file_id"])
        request("PUT", ticket["put_url"], data=content, headers=ticket["required_headers"], status=204)
        self.call("PUT", f"/uploads/{photo}/completion", token=token)
        return photo

    def has_photo(self, token, photo, content):
        try:
            access = self.call("GET", f"/media/{photo}/access", token=token)
            return request("GET", access["read_url"]) == content
        except HTTPError as error:
            if error.code not in (403, 404):
                raise
            error.close()
            return False


def compose_command():
    env_file = ROOT / ".env.demo"
    try:
        with env_file.open("x", encoding="ascii") as stream:
            stream.write(f"POSTGRES_PASSWORD={secrets.token_hex(24)}\n")
            stream.write(f"MEDIA_SIGNING_KEY={secrets.token_hex(32)}\n")
    except FileExistsError:
        pass
    return ["docker", "compose", "--env-file", str(env_file), "-p", "biked-demo"]


def run_sql(command, sql, env):
    result = subprocess.run(command, input=sql.encode("utf-8"), stdout=subprocess.PIPE,
                            cwd=ROOT, env=env)
    if result.returncode:
        raise RuntimeError("PostgreSQL не применил демо-данные. Детали выше.")
    return result.stdout.decode("utf-8").strip()


def load_media(api, sql_command, env):
    sessions = {}
    try:
        for login, purpose, key, filename in ASSETS:
            if login not in sessions:
                session = api.login(login)
                sessions[login] = session["token"]
                if UUID(session["user_id"]) != identifier(login):
                    raise RuntimeError(f"API и PostgreSQL не совпадают для аккаунта {login}")

            asset = ROOT / "demo" / "assets" / filename
            content = asset.read_bytes()
            mime = "image/png" if asset.suffix == ".png" else "image/jpeg"
            table, owner_field, photo_field, assignment = ATTACHMENTS[purpose]
            target = f"id = '{identifier(key)}' AND {owner_field} = '{identifier(login)}'"
            current = run_sql(sql_command, f"SELECT coalesce({photo_field}::text, '-') "
                              f"FROM app.{table} WHERE {target};", env)
            if not current:
                raise RuntimeError(f"Нет демо-записи для привязки {filename} к {key}")
            token = sessions[login]
            if current != "-" and api.has_photo(token, UUID(current), content):
                print(f"Уже загружено: {login} / {purpose} / {filename}")
                continue

            photo = api.upload(token, purpose, mime, content)
            attached = run_sql(sql_command, f"UPDATE app.{table} SET {assignment.format(photo=photo)} "
                               f"WHERE {target} RETURNING id;", env)
            if not attached:
                raise RuntimeError(f"Нет демо-записи для привязки {filename} к {key}")
            print(f"Загружено: {login} / {purpose} / {filename}")
    finally:
        for token in sessions.values():
            try:
                api.call("DELETE", "/auth/sessions/current", token=token, status=204)
            except (URLError, RuntimeError) as error:
                print(f"Не удалось завершить служебную сессию: {error}", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--existing", action="store_true", help="use a running demo stack and local psql")
    parser.add_argument("--api-url", help="API base ending in /api/v1")
    args = parser.parse_args()
    env = os.environ.copy()
    env["PGCLIENTENCODING"] = "UTF8"
    for _, _, _, filename in ASSETS:
        if not (ROOT / "demo" / "assets" / filename).is_file():
            raise RuntimeError(f"Не найден демо-файл {filename}")

    psql = ["psql", "-XqAt", "-v", "ON_ERROR_STOP=1", "-f", "-"]
    port = env.get("BIKED_HTTP_PORT", "8080")
    default_public_url = f"http://127.0.0.1:{port}"
    if args.existing:
        database_url = env.get("BIKED_DEMO_DATABASE_URL")
        if not database_url or not args.api_url:
            parser.error("--existing требует BIKED_DEMO_DATABASE_URL и --api-url")
        sql_command = psql + ["--dbname", database_url]
    else:
        compose = compose_command()
        env.setdefault("PUBLIC_URL", default_public_url)
        subprocess.run(compose + ["up", "--build", "-d", "gateway"], cwd=ROOT, env=env, check=True)
        sql_command = compose + ["exec", "-T", "-e", "PGCLIENTENCODING=UTF8", "db"] + psql + ["-U", "biked", "-d", "biked"]

    api = API(args.api_url or default_public_url + "/api/v1")
    for attempt in range(20):
        try:
            api.call("GET", "/openapi.json")
            break
        except (URLError, RuntimeError):
            if attempt == 19:
                raise
            time.sleep(1)

    fixtures = ROOT / "database" / "demo"
    plans = json.loads((fixtures / "routes.json").read_text(encoding="utf-8"))
    # Pass a quoted psql variable on stdin to avoid platform limits on command length.
    value = json.dumps(plans, separators=(",", ":")).replace("'", "''")
    seed = (fixtures / "001_seed.sql").read_text(encoding="utf-8")
    run_sql(sql_command, f"\\set plans '{value}'\n" + seed, env)
    load_media(api, sql_command, env)
    print(f"Демо готово: {api.base}. Вход: F1amex / {PASSWORD}")


if __name__ == "__main__":
    try:
        main()
    except HTTPError as error:
        with error:
            detail = error.read().decode("utf-8", errors="replace")
        print(f"Ошибка API: HTTP {error.code} {detail}", file=sys.stderr)
        sys.exit(1)
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
