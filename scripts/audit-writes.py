#!/usr/bin/env python3
"""Check every write endpoint's request body against a real Hermes gateway.

The read side is covered by `audit-models.py`. This one covers the other half:
the app's POST/PUT/PATCH bodies, which a wrong shape refuses with a 422 or a
400 before anything happens. Two real defects came out of this: `model/set`
omitted the required `scope`, and `saveConfig` sent the record unwrapped.

    HERMES_HOME=/tmp/hermes-shape-home \\
      HERMES_DASHBOARD_SESSION_TOKEN=audit-token-123 \\
      hermes dashboard --port 8899 --host 127.0.0.1 --skip-build --no-open &

    python3 scripts/audit-writes.py
"""
import json
import os
import re
import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
BASE = os.environ.get("BASE", "http://127.0.0.1:8899")
TOKEN = os.environ.get("HERMES_AUDIT_TOKEN", "audit-token-123")

# A value the gateway will accept, per field name.
SAMPLES = {
    "name": "apple-notes",
    "identifier": "apple-notes",
    "key": "NOPE",
    "value": "test",
    "provider": "nous",
    "model": "claude-sonnet-4-5",
    "scope": "main",
    "task": "",
    "paused": True,
    "enabled": True,
    "locked": True,
    "backend": "local",
    "content": "test",
    "target": "memory",
    "session_id": "session",
    "code": "test",
    "path": "/tmp",
    "file": "README.md",
    "new_name": "renamed",
    "prompt": "hello",
    "title": "test",
    "schedule": "daily",
    "deliver": "local",
    "blueprint": "morning-brief",
    "public_url": "",
    "mode": "lan",
    "reasoning_effort": "medium",
    "base_url": "",
    "confirm_expensive_model": False,
}


def render(kind, argument):
    """The Swift body literal, rendered the way the gateway must see it."""
    value = argument.strip().strip('"')
    if kind == "string":
        return SAMPLES.get(value, value)
    if kind == "bool":
        return True
    if kind == "number":
        return 1
    if kind == "object":
        return {}
    if kind == "array":
        return []
    return value


def bodies():
    """(method, endpoint, body) for every write call in the Swift sources."""
    found = {}
    for path in (ROOT / "HermesIOS").rglob("*.swift"):
        text = path.read_text()
        pattern = re.compile(
            r'(post|put|patch|postRaw)\(\s*\n?\s*"([^"]+)"'
            r'(?P<mid>[^)]*?)body:\s*\[(?P<body>[^\]]*)\]',
            re.S,
        )
        for match in pattern.finditer(text):
            verb = match.group(1).upper().replace("RAW", "")
            endpoint = match.group(2)
            rendered = {}
            for key, kind, argument in re.findall(
                r'"(\w+)":\s*\.(\w+)\(([^)]*)\)', match.group("body")
            ):
                rendered[key] = render(kind, argument)
            if rendered:
                found.setdefault((verb, endpoint), rendered)
    return found


def call(verb, endpoint, body):
    result = subprocess.run(
        ["curl", "-s", "-m", "12", "-o", "/tmp/audit-write.json", "-w", "%{http_code}",
         "-X", verb, "-H", f"X-Hermes-Session-Token: {TOKEN}",
         "-H", "Content-Type: application/json",
         "-d", json.dumps(body), f"{BASE}{endpoint}"],
        capture_output=True, text=True,
    )
    payload = open("/tmp/audit-write.json").read()[:160].replace("\n", " ")
    return result.stdout.strip(), payload


def main():
    problems = []
    checked = 0
    print(f"{'METHOD':<7} {'ENDPOINT':<46} {'CODE':<6} NOTE")
    for (verb, endpoint), body in sorted(bodies().items()):
        if "{" in endpoint:
            continue
        code, payload = call(verb, endpoint, body)
        checked += 1
        note = ""
        if code in ("404", "405"):
            # The route may exist under another method, or the name in the body
            # may simply not exist — "not found" for a row the gateway knows
            # about is a business answer, not a missing endpoint.
            if any(word in payload.lower() for word in ("not found", "not a valid", "no subscription")):
                note = "路由存在；該名稱不存在（合理）"
            else:
                alt = {m: call(m, endpoint, body)[0] for m in ("GET", "POST", "PUT")}
                if all(v in ("404", "405") for v in alt.values()):
                    note = "路由不存在"
                    problems.append((verb, endpoint, code, payload))
                else:
                    note = f"路由存在於其他方法 {alt}"
        elif code == "422":
            note = f"主體不符 → {payload}"
            problems.append((verb, endpoint, code, payload))
        else:
            note = payload[:70]
        print(f"{verb:<7} {endpoint:<46} {code:<6} {note}")

    print(f"\n實際檢查 {checked} 個寫入端點")
    if not problems:
        print("沒有發現主體或路由問題。")
        return 0
    print(f"\n{len(problems)} 個有問題：")
    for verb, endpoint, code, payload in problems:
        print(f"  {verb} {endpoint} → {code}  {payload}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
