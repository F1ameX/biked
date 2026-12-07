"""Exercise both bike-fit outcomes through the running local gateway."""
import argparse
import json
import os
import time
from pathlib import Path
from urllib.request import Request, urlopen
from uuid import uuid4

ROOT = f"http://localhost:{os.environ.get('BIKED_LOCAL_PORT', '8080')}/api/v1"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("samples", type=Path, nargs="?", default=Path(".ml-models/samples"))
parser.add_argument("--reference-side", type=Path, help="Directory with attempt-1.mp4 and attempt-2.mp4")
args = parser.parse_args()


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


def run_sample(name, token, side, rear, expected="completed", assessment=None, action=None):
    clips = [upload(path, token) for path in (side, rear)]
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
                if assessment and not report["summary"].startswith(assessment):
                    raise RuntimeError(f"Expected assessment {assessment}, got {report['summary']}")
                if action and action not in report["recommendations"][0]:
                    raise RuntimeError(f"Expected saddle action {action}, got {report['recommendations']}")
            elif "Недостаточно кадров" not in job.get("failure", {}).get("reason", ""):
                raise RuntimeError(f"Expected rejection for missing pose, got {job}")
            print(json.dumps({"sample": name, **job}, ensure_ascii=False, indent=2), flush=True)
            return job
        time.sleep(1)
    raise RuntimeError(f"{name}: timed out")


session = api("/auth/register", "POST", {
    "login": f"fit-smoke-{uuid4()}", "password": str(uuid4())
})
token = session["token"]
if args.reference_side:
    # A shared rear clip exercises the two-video upload without changing the side comparator.
    rear = args.samples / "positive-rear.mp4"
    run_sample("before", token, args.reference_side / "attempt-1.mp4", rear,
               assessment="Угол сгибания колена выше рекомендуемого диапазона", action="поднять седло на 5 мм")
    after = run_sample("after", token, args.reference_side / "attempt-2.mp4", rear,
                       assessment="Угол сгибания колена в рекомендуемом диапазоне", action="Оставьте текущую высоту")
    if not any("изменение +" in text for text in after["result"]["recommendations"]):
        raise RuntimeError("Expected a higher extension angle in the second report")
else:
    for name, status in (("positive", "completed"), ("negative", "failed")):
        run_sample(name, token, args.samples / f"{name}-side.mp4",
                   args.samples / f"{name}-rear.mp4", status)
