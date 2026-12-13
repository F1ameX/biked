"""Integration scenarios through the actual REST gateway on an isolated database."""
import base64
import json
import os
import subprocess
import uuid
from urllib.request import Request, urlopen
from urllib.error import HTTPError

base = os.environ["PUBLIC_URL"] + "/api/v1"


def call(method, path, token=None, body=None, expect=200):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    data = None if body is None else json.dumps(body).encode()
    try:
        response = urlopen(Request(base + path, data=data, method=method, headers=headers), timeout=12)
    except HTTPError as exc:
        response = exc
    with response:
        raw = response.read()
        result = json.loads(raw) if raw else None
        assert response.status == expect, (method, path, response.status, result)
        return result


def create(login):
    return call("POST", "/auth/register", body={"login": login, "password": "test password"}, expect=201)


def identifier():
    return str(uuid.uuid4())


alice, bob = create("alice"), create("bob")
a, b = alice["token"], bob["token"]
call("POST", "/auth/register", body={"login": "Alice", "password": "test password"}, expect=409)
call("POST", "/auth/sessions", body={"login": "alice", "password": "wrong"}, expect=401)
call("POST", "/auth/sessions", body={"login": "alice", "password": "test password"}, expect=201)
assert call("GET", "/me", a)["display_name"] == "alice"
call("PATCH", "/me", a, {"visibility": "private", "bio": "Тест"})
assert call("PATCH", "/me", a, {"bio": ""})["bio"] == ""
assert call("GET", "/me", a)["bio"] == ""
call("GET", "/users/" + alice["user_id"], b, expect=404)
start, end = "2026-12-01T10:00:00Z", "2026-12-01T10:04:00Z"
ride = {"client_id": identifier(), "started_at": start, "ended_at": end, "track": [
    {"lat": 55, "lon": 82, "time": start, "segment": 0},
    {"lat": 55.001, "lon": 82, "time": "2026-12-01T10:01:00Z", "segment": 0},
    {"lat": 56, "lon": 82, "time": "2026-12-01T10:03:00Z", "segment": 1},
    {"lat": 56.001, "lon": 82, "time": end, "segment": 1}]}
saved = call("POST", "/rides", a, ride, 201)
assert 221 < saved["distance_m"] < 224 and saved["duration_s"] == 120
assert call("POST", "/rides", a, ride, 201)["id"] == saved["id"]
call("POST", "/rides", a, dict(ride, ended_at="2026-12-01T10:05:00Z"), 409)
assert call("GET", "/me/stats", a)["ride_count"] == 1
call("GET", "/rides/" + saved["id"], b, expect=404)
assert call("GET", "/me/history", a)["items"][0]["object_id"] == saved["id"]
post = call("POST", "/posts", a, {"text":"Тренировка", "visibility":"followers"}, 201)["id"]
call("GET", "/posts/"+post,b,expect=404)
call("PUT", "/users/"+alice["user_id"]+"/follow", b, expect=204)
call("PUT", "/posts/"+post+"/like", b, expect=204)
call("PUT", "/posts/"+post+"/like", b, expect=204)
assert call("GET", "/posts/"+post,b)["likes"] == 1
call("POST", "/posts/"+post+"/comments", b, {"text":"Отлично"}, 201)
assert len(call("GET", "/me/notifications",a)["items"]) == 2
event = call("POST", "/events", a, {"title":"Заезд","description":"Парк","starts_at":"2099-12-01T10:00:00Z","meeting_place":"Вход"},201)["id"]
event_path = "/events/" + event
membership = event_path + "/membership"
participants = event_path + "/participants"
call("PUT", membership, b, expect=204)
assert {item["user_id"] for item in call("GET", participants, b)["items"]} == {alice["user_id"], bob["user_id"]}
call("DELETE", membership, b, expect=204)
call("DELETE", membership, b, expect=204)
left = call("GET", event_path, b)
assert not left["joined"] and left["participants"] == 1
call("GET", participants, b, expect=403)
assert [item["user_id"] for item in call("GET", participants, a)["items"]] == [alice["user_id"]]
call("PUT", membership, b, expect=204)
call("PUT", membership, b, expect=204)
assert call("GET", event_path, b)["participants"] == 2

subprocess.run(["psql", "-Xq", "-v", "ON_ERROR_STOP=1", os.environ["DATABASE_URL"], "-c",
                f"update app.events set starts_at = now() - interval '1 minute' where id = '{uuid.UUID(event)}'"], check=True)
assert call("GET", event_path, b)["registration"] == "ended"
call("DELETE", membership, b, expect=409)
call("PUT", membership, b, expect=204)
charlie = create("charlie")
assert call("PUT", membership, charlie["token"], expect=409)
assert call("GET", event_path, b)["joined"]
assert {item["user_id"] for item in call("GET", participants, b)["items"]} == {alice["user_id"], bob["user_id"]}
goal = call("POST","/me/goals",a,{"title":"Первая поездка","metric":"ride_count","target":1,"starts_at":"2026-11-01T00:00:00Z","ends_at":"2027-01-01T00:00:00Z"},201)
assert goal["progress"] == 1 and len(call("GET","/me/achievements",a)["items"]) == 1
chat = call("POST","/chats",a,{"peer_id":bob["user_id"]})["id"]
msg = {"text":"Привет", "client_id":identifier()}
first=call("POST","/chats/"+chat+"/messages",a,msg,201)
assert call("POST","/chats/"+chat+"/messages",a,msg,201)["id"] == first["id"]
call("DELETE","/me/chats/"+chat,b,expect=204)
assert not call("GET","/chats",b)["items"]
assert len(call("GET","/chats",a)["items"]) == 1

def upload(token,purpose,mime,payload):
    ticket=call("POST","/uploads",token,{"purpose":purpose,"content_type":mime,"size_bytes":len(payload)},201)
    with urlopen(Request(ticket["put_url"],method="PUT",headers=ticket["required_headers"],data=payload)) as res:
        assert res.status == 204
    call("PUT","/uploads/"+ticket["file_id"]+"/completion",token)
    return ticket["file_id"]

photo=upload(a,"listing","image/png",base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6TxAAAAAASUVORK5CYII="))
call("GET","/media/"+photo+"/access",b,expect=403)
listing=call("POST","/listings",a,{"title":"Шлем","description":"Лёгкий","condition":"new","category":"gear","price_minor":1500,"currency":"RUB","location":"Новосибирск","photos":[photo]},201)["id"]
assert call("GET","/listings?q=%D0%A8&max_price_minor=2000",b)["items"][0]["id"]==listing
assert call("PUT","/listings/"+listing+"/dialog",b)["id"] == chat
assert call("GET","/media/"+photo+"/access",b)["read_url"]
report=call("POST","/reports",b,{"target_type":"listing","target_id":listing,"reason":"Проверка"},201)
assert report["status"]=="open"
call("GET","/moderation/reports",b,expect=403)
for view in ("front", "rear"):
    fit = {"client_id": identifier(), "side_video_id": photo, "second_video_id": identifier(),
           "second_view": view, "bike_model": "Bike", "height_cm": 175}
    call("POST", "/bike-fit/sessions", a, fit, 403)
    call("POST", "/bike-fit/sessions", a, dict(fit, second_video_id=photo), 422)
    call("POST", "/bike-fit/sessions", a, dict(fit, second_view="side"), 422)
    clips = [upload(a, "bikefit", "video/mp4", bytes.fromhex("000000146674797069736f6d0000000069736f6d") + bytes([i])) for i in range(2)]
    job = call("POST", "/bike-fit/sessions", a, dict(fit, side_video_id=clips[0], second_video_id=clips[1]), 202)
    assert job["status"] == "queued"

for path in ["/users?q=bob","/me/following","/me/followers","/me/events","/me/challenges","/me/posts","/routes","/events","/challenges","/rankings?metric=distance_m&starts_at=2026-01-01T00:00:00Z&ends_at=2027-01-01T00:00:00Z","/bike-fit/sessions","/me/notification-preferences"]:
    call("GET",path,a)
call("DELETE","/auth/sessions/current",a,expect=204)
call("GET","/me",a,expect=401)
print("Passed REST integration scenarios")
