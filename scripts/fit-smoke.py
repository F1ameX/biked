"""Exercise both bike-fit outcomes through the running local gateway."""
import json
import os
import sys
import time
from pathlib import Path
from urllib.request import Request, urlopen
from uuid import uuid4

ROOT = f"http://localhost:{os.environ.get('BIKED_LOCAL_PORT', '8080')}/api/v1"
samples = Path(sys.argv[1] if len(sys.argv) > 1 else ".ml-models/samples")


def api(path, method="GET", payload=None, token=None):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    data = json.dumps(payload).encode() if payload is not None else None
    with urlopen(Request(ROOT + path, data, headers, method=method), timeout=15) as response:
        return json.load(response)


def upload(path, token):
    data = path.read_bytes()
    ticket = api("/uploads", "POST", {
        "purpose": "bikefit", "content_type": "video/mp4", "size_bytes": len(data)
    }, token)
    with urlopen(Request(ticket["put_url"], data, ticket["required_headers"], method="PUT"), timeout=15):
        pass
    api(f"/uploads/{ticket['file_id']}/completion", "PUT", token=token)
    return ticket["file_id"]


def run_sample(name, token, expected):
    clips = [upload(samples / f"{name}-{view}.mp4", token) for view in ("side", "rear")]
    job = api("/bike-fit/sessions", "POST", {
        "client_id": str(uuid4()), "side_video_id": clips[0], "second_video_id": clips[1],
        "second_view": "rear", "height_cm": 175, "bike_model": "Bike Fit Smoke Test",
    }, token)
    for _ in range(120):
        job = api(f"/bike-fit/sessions/{job['id']}", token=token)
        status = job["status"]
        if status in ("completed", "failed"):
            if status != expected:
                raise RuntimeError(f"Expected {expected}, got {job}")
            if status == "completed":
                report = job["result"]
                if "\n\n" not in report["summary"] or not report["recommendations"]:
                    raise RuntimeError("Completed with baseline measurements but no LLM report")
            elif "Недостаточно кадров" not in job.get("failure", {}).get("reason", ""):
                raise RuntimeError(f"Expected rejection for missing pose, got {job}")
            print(json.dumps({"sample": name, **job}, ensure_ascii=False, indent=2), flush=True)
            return
        time.sleep(1)
    raise RuntimeError(f"{name}: timed out")


session = api("/auth/register", "POST", {
    "login": f"fit-smoke-{uuid4()}", "password": str(uuid4())
})
run_sample("positive", session["token"], "completed")
run_sample("negative", session["token"], "failed")
