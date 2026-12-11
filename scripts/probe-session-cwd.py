#!/usr/bin/env python3
"""Check the working directory the phone sends with `session.create`.

The gateway refuses a cwd that is not an absolute path to a directory that
exists (gateway/session_policy.py), so a folder that was deleted has to fail
the create. The phone then retries without the cwd and blames the folder only
when that second attempt is the one that works.

    python3 scripts/probe-session-cwd.py

Starts the mock gateway on a free port, drives three creates over the socket
and prints what the gateway answered.
"""
import asyncio
import json
import os
import socket
import subprocess
import sys
import time

import websockets

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def free_port() -> int:
    with socket.socket() as probe_socket:
        probe_socket.bind(("127.0.0.1", 0))
        return probe_socket.getsockname()[1]


async def call(ws, next_id, method, **params):
    next_id[0] += 1
    rid = next_id[0]
    await ws.send(json.dumps({"jsonrpc": "2.0", "id": rid, "method": method, "params": params}))
    while True:
        frame = json.loads(await ws.recv())
        if frame.get("id") == rid:
            return frame


async def probe(port: int) -> int:
    url = f"ws://127.0.0.1:{port}/api/ws"
    next_id = [0]
    failures = 0
    async with websockets.connect(url, subprotocols=["hermes-gateway-v1"]) as ws:
        missing = await call(ws, next_id, "session.create", source="desktop", cwd="/definitely/not/here")
        error = missing.get("error") or {}
        print("bad cwd ->", json.dumps(error, ensure_ascii=False))
        if not error:
            print("FAIL: the gateway accepted a cwd that does not exist")
            failures += 1

        good = await call(ws, next_id, "session.create", source="desktop", cwd=ROOT)
        if good.get("result"):
            print("good cwd -> ok")
        else:
            print("FAIL: the gateway refused an existing cwd:", json.dumps(good.get("error"), ensure_ascii=False))
            failures += 1

        plain = await call(ws, next_id, "session.create", source="desktop")
        if plain.get("result"):
            print("no cwd -> ok")
        else:
            print("FAIL: the gateway refused a create without a cwd:", json.dumps(plain.get("error"), ensure_ascii=False))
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
