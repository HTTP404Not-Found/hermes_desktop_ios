#!/usr/bin/env python3
"""Check the unread watermark contract the background-finished light relies on.

The gateway derives the listing's unread flag from the read watermark
(persistence sqlite session_unread: activity postdates last_read_at; a NULL
watermark is never-tracked and reads as read, 0 marks unread) and never
writes the flag on the message path. The phone reloads the list when a turn
ends and when the history drawer opens, so a row that finished in the
background lights up on the next read.

    python3 scripts/probe-session-unread.py

Starts the mock gateway on a free port and drives the REST + WS path.
"""
import asyncio
import json
import os
import socket
import subprocess
import sys
import time
import urllib.request

import websockets

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MARKER = "探針背景完成的對話"


def free_port() -> int:
    with socket.socket() as probe_socket:
        probe_socket.bind(("127.0.0.1", 0))
        return probe_socket.getsockname()[1]


def http(method: str, url: str, body=None):
    request = urllib.request.Request(url, method=method)
    request.add_header("Content-Type", "application/json")
    data = json.dumps(body).encode("utf-8") if body is not None else None
    with urllib.request.urlopen(request, data=data, timeout=10) as response:
        return json.loads(response.read().decode("utf-8"))


def listing(port: int):
    page = http("GET", f"http://127.0.0.1:{port}/api/sessions?limit=50")
    return {row["id"]: row for row in page.get("sessions", [])}


async def ws_call(ws, next_id, method, **params):
    next_id[0] += 1
    rid = next_id[0]
    await ws.send(json.dumps({"jsonrpc": "2.0", "id": rid, "method": method, "params": params}))
    while True:
        frame = json.loads(await ws.recv())
        if frame.get("id") == rid:
            return frame


async def probe(port: int) -> int:
    failures = 0
    base = f"http://127.0.0.1:{port}"

    # 1. The seeded watermarks: 0.0 marks unread, NULL (never tracked) reads read.
    rows = listing(port)
    gateway = rows.get("sess-gateway") or {}
    phone = rows.get("sess-ios-port") or {}
    print("seed sess-gateway ->", gateway.get("unread"))
    print("seed sess-ios-port ->", phone.get("unread"))
    if gateway.get("unread") is not True:
        print("FAIL: the 0.0 watermark did not read unread")
        failures += 1
    if phone.get("unread") is not False:
        print("FAIL: a NULL watermark did not read read")
        failures += 1

    # 2. The PATCH writes the watermark in both directions.
    snapshot = http("GET", base + "/api/sessions/sess-ios-port/mutation-snapshot")
    revision = snapshot.get("runtime_revision")
    for value, expected in ((True, True), (False, False)):
        http("PATCH", base + "/api/sessions/sess-ios-port", {
            "request_id": "probe-" + os.urandom(4).hex(),
            "expected_revision": revision,
            "unread": value,
        })
        seen = (listing(port).get("sess-ios-port") or {}).get("unread")
        print("PATCH unread=", value, "->", seen)
        if seen is not expected:
            print("FAIL: the watermark write did not take:", value)
            failures += 1

    # 3. Activity after the watermark re-lights the row: the C9 case.
    async with websockets.connect(f"ws://127.0.0.1:{port}/api/ws", subprotocols=["hermes-gateway-v1"]) as ws:
        next_id = [0]
        created = await ws_call(ws, next_id, "session.create", source="desktop")
        runtime = (created.get("result") or {}).get("session_id") or ""
        if not runtime:
            print("FAIL: session.create answered no runtime id:", json.dumps(created, ensure_ascii=False))
            return failures + 1
        await ws_call(ws, next_id, "prompt.submit", session_id=runtime, text=MARKER)
        rows = listing(port)
        fresh = next((row for row in rows.values() if str(row.get("title") or "").startswith(MARKER)), None)
        if fresh is None:
            print("FAIL: the first prompt did not materialize the row")
            return failures + 1
        sid = fresh["id"]
        snapshot = http("GET", base + f"/api/sessions/{sid}/mutation-snapshot")
        http("PATCH", base + f"/api/sessions/{sid}", {
            "request_id": "probe-" + os.urandom(4).hex(),
            "expected_revision": snapshot.get("runtime_revision"),
            "unread": False,
        })
        print("marked read ->", (listing(port).get(sid) or {}).get("unread"))
        await ws_call(ws, next_id, "prompt.submit", session_id=runtime, text=MARKER + " 第二段")
    deadline = time.time() + 15
    lit = False
    while time.time() < deadline:
        if (listing(port).get(sid) or {}).get("unread") is True:
            lit = True
            break
        time.sleep(0.3)
    print("background activity ->", "lit" if lit else "not lit")
    if not lit:
        print("FAIL: activity after the watermark did not light the row")
        failures += 1
    return failures


def main() -> int:
    port = free_port()
    env = dict(os.environ, MOCK_PORT=str(port))
    proc = subprocess.Popen(
        [sys.executable, os.path.join(ROOT, "scripts", "mock-gateway.py")],
        env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )
    try:
        deadline = time.time() + 10
        while time.time() < deadline:
            try:
                with socket.create_connection(("127.0.0.1", port), timeout=0.3):
                    break
            except OSError:
                time.sleep(0.1)
        failures = asyncio.run(probe(port))
    finally:
        proc.terminate()
        proc.wait(timeout=5)
    print("failures:", failures)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
