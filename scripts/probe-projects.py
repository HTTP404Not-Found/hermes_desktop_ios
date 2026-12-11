#!/usr/bin/env python3
"""Check the move-to-project contract: the project list, the membership write
and the workspace move.

The desktop moves a conversation into a project with two writes: the
workspace follows the project root folder (`session.workspace.move`) and the
membership write files the project onto the conversation (`session.mutate`
operation `sidebar`, payload `project_membership`). The gateway validates the
membership shape (persistence/authority/runtime.py parse_project_membership)
and refuses an unknown or archived project as invalid_project.

    python3 scripts/probe-projects.py

Starts the mock gateway on a free port and drives the REST + WS path.
"""
import asyncio
import json
import os
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

import websockets

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SESSION = "sess-ios-port"


def free_port() -> int:
    with socket.socket() as probe_socket:
        probe_socket.bind(("127.0.0.1", 0))
        return probe_socket.getsockname()[1]


def http(method: str, url: str, body=None):
    request = urllib.request.Request(url, method=method)
    request.add_header("Content-Type", "application/json")
    data = json.dumps(body).encode("utf-8") if body is not None else None
    try:
        with urllib.request.urlopen(request, data=data, timeout=10) as response:
            return response.status, json.loads(response.read().decode("utf-8"))
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read().decode("utf-8"))


def listing(port: int):
    _, page = http("GET", f"http://127.0.0.1:{port}/api/sessions?limit=50")
    return {row["id"]: row for row in page.get("sessions", [])}


async def ws_call(ws, next_id, method, **params):
    next_id[0] += 1
    rid = next_id[0]
    await ws.send(json.dumps({"jsonrpc": "2.0", "id": rid, "method": method, "params": params}))
    while True:
        frame = json.loads(await ws.recv())
        if frame.get("id") == rid:
            return frame


def patch_membership(port: int, membership):
    base = f"http://127.0.0.1:{port}"
    _, snapshot = http("GET", base + f"/api/sessions/{SESSION}/mutation-snapshot")
    return http("PATCH", base + f"/api/sessions/{SESSION}", {
        "request_id": "probe-" + os.urandom(4).hex(),
        "expected_revision": snapshot.get("runtime_revision"),
        "project_membership": membership,
    })


async def probe(port: int) -> int:
    failures = 0
    base = f"http://127.0.0.1:{port}"

    async with websockets.connect(f"ws://127.0.0.1:{port}/api/ws", subprotocols=["hermes-gateway-v1"]) as ws:
        next_id = [0]

        # 1. The project list: every project, archived included.
        listed = await ws_call(ws, next_id, "projects.list")
        projects = (listed.get("result") or {}).get("projects") or []
        names = sorted(project.get("name") or "" for project in projects)
        print("projects.list ->", names)
        if len(projects) != 3:
            print("FAIL: the project list carried", len(projects), "projects")
            failures += 1
        if not any(project.get("archived") for project in projects):
            print("FAIL: the archived project was left out of the listing")
            failures += 1

        # 2. The workspace move re-homes the conversation.
        moved = await ws_call(ws, next_id, "session.workspace.move",
                              session_key=SESSION, cwd="/Users/you/Documents/notes")
        if moved.get("error"):
            print("FAIL: the workspace move was refused:", json.dumps(moved["error"], ensure_ascii=False))
            failures += 1
        cwd = (listing(port).get(SESSION) or {}).get("cwd")
        print("workspace move ->", cwd)
        if cwd != "/Users/you/Documents/notes":
            print("FAIL: the workspace move did not change the row")
            failures += 1

    # 3. The membership write files the project onto the conversation.
    status, body = patch_membership(port, {"state": "assigned", "project_id": "proj-docs"})
    print("membership assigned ->", status, (listing(port).get(SESSION) or {}).get("project_id"))
    if status != 200 or (listing(port).get(SESSION) or {}).get("project_id") != "proj-docs":
        print("FAIL: the membership write did not take:", json.dumps(body, ensure_ascii=False))
        failures += 1

    # 4. A malformed membership is refused.
    status, body = patch_membership(port, {"state": "assigned"})
    print("membership without a project ->", status, body.get("detail"))
    if status != 400 or body.get("detail") != "invalid_params":
        print("FAIL: a malformed membership was accepted")
        failures += 1

    # 5. An unknown project is refused.
    status, body = patch_membership(port, {"state": "assigned", "project_id": "proj-nope"})
    print("membership for an unknown project ->", status, body.get("detail"))
    if status != 400 or body.get("detail") != "invalid_project":
        print("FAIL: an unknown project was accepted")
        failures += 1

    # 6. An archived project is refused as well.
    status, body = patch_membership(port, {"state": "assigned", "project_id": "proj-archived"})
    print("membership for an archived project ->", status, body.get("detail"))
    if status != 400 or body.get("detail") != "invalid_project":
        print("FAIL: an archived project was accepted")
        failures += 1

    # 7. Detaching leaves an empty project id.
    status, body = patch_membership(port, {"state": "detached"})
    project_id = (listing(port).get(SESSION) or {}).get("project_id")
    print("membership detached ->", status, repr(project_id))
    if status != 200 or project_id not in ("", None):
        print("FAIL: the detach write did not take")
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
