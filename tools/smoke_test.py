#!/usr/bin/env python3
"""Boot the server headlessly on a built place before publishing it.

Uploads build/Knuckledust.rbxl as a *saved* (unpublished) version, runs tools/smoke_server.luau
on it through Open Cloud Luau execution and prints the log. Exit code 0 only on "SMOKE OK".
Needs an Open Cloud key (env ROBLOX_API_KEY) with universe-places:write and
universe.place.luau-execution-session:write for the universe.
"""
import json, os, sys, time, urllib.request, urllib.error

UNIVERSE, PLACE = "10784154856", "115902839804555"
KEY = os.environ.get("ROBLOX_API_KEY", "dummy")
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)


def call(method, url, body=None, ctype="application/json"):
    data = body if isinstance(body, (bytes, type(None))) else json.dumps(body).encode()
    req = urllib.request.Request(url, data=data, method=method, headers={"x-api-key": KEY, "Content-Type": ctype})
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        sys.exit(f"HTTP {e.code} {url}: {e.read().decode()[:500]}")


place = open(os.path.join(ROOT, "build", "Knuckledust.rbxl"), "rb").read()
ver = call("POST", f"https://apis.roblox.com/universes/v1/{UNIVERSE}/places/{PLACE}/versions?versionType=Saved", place, "application/octet-stream")["versionNumber"]
print(f"saved version {ver} (not published)")
script = open(os.path.join(HERE, "smoke_server.luau"), encoding="utf-8").read()
base = "https://apis.roblox.com/cloud/v2/"
task = call("POST", f"{base}universes/{UNIVERSE}/places/{PLACE}/versions/{ver}/luau-execution-session-tasks", {"script": script, "timeout": "240s"})
while task.get("state") in ("QUEUED", "PROCESSING", None):
    time.sleep(4)
    task = call("GET", base + task["path"])
logs = call("GET", base + task["path"] + "/logs?view=STRUCTURED")
text = []
for chunk in logs.get("luauExecutionSessionTaskLogs", []):
    for m in chunk.get("structuredMessages", []):
        text.append(m.get("message", ""))
print("\n".join(text))
if task.get("state") != "COMPLETE":
    print(json.dumps(task.get("error"), indent=1))
sys.exit(0 if any(t.startswith("SMOKE OK") for t in text) else 1)
