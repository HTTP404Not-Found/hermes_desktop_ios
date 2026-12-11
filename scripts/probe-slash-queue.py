#!/usr/bin/env python3
"""Check the three slash calls the phone now makes: the queue, the steer and the usage report.

The composer queue of a canonical session is the owner's own FIFO: a queued
admission on prompt.submit that starts no turn. The steer reaches a running
turn and the gateway wants the execution generation of the turn it corrects.
The usage report is the owner's own, asked for through slash.exec.

    python3 scripts/probe-slash-queue.py

Starts the mock gateway on a free port and drives the three calls.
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
        created = await call(ws, next_id, "session.create", source="desktop")
        result = created.get("result") or {}
        runtime = result.get("session_id") or ""
        if not runtime:
            print("FAIL: session.create answered no runtime id", json.dumps(created, ensure_ascii=False))
            return 1

        queued = await call(ws, next_id, "prompt.submit", session_id=runtime, text="排入佇列的訊息", queued=True)
        receipt = queued.get("result") or {}
        admission = receipt.get("admission_id") or ""
        print("queued admission ->", receipt.get("status"), admission)
        if not admission:
            print("FAIL: a queued admission carried no admission id:", json.dumps(queued, ensure_ascii=False))
            failures += 1

        steered = await call(ws, next_id, "session.steer", session_id=runtime, text="引導", execution_generation=7)
        status = (steered.get("result") or {}).get("status")
        print("steer with a generation ->", status)
        if status != "queued":
            print("FAIL: the steer was not accepted:", json.dumps(steered, ensure_ascii=False))
            failures += 1

        refused = await call(ws, next_id, "session.steer", session_id=runtime, text="引導")
        error = refused.get("error") or {}
        print("steer without a generation ->", json.dumps(error, ensure_ascii=False))
        if not error:
            print("FAIL: a steer without an execution generation was accepted")
            failures += 1

        report = await call(ws, next_id, "slash.exec", session_id=runtime, command="usage")
        output = (report.get("result") or {}).get("output") or ""
        print("usage report ->", output.replace("\n", " | "))
        if not output:
            print("FAIL: the usage report carried no output:", json.dumps(report, ensure_ascii=False))
            failures += 1

        # A running turn: the gateway queues the message into the owner's
        # FIFO and answers the status ALONE — no admission id
        # (tui_gateway/session_auto_continue.py:400-455). A client that only
        # reads the admission id would call this a failure.
        started = await call(ws, next_id, "prompt.submit", session_id=runtime, text="先跑一輪")
        if (started.get("result") or {}).get("status") != "streaming":
            print("FAIL: the turn did not start:", json.dumps(started, ensure_ascii=False))
            failures += 1
        busy = await call(ws, next_id, "prompt.submit", session_id=runtime, text="忙碌時排入的訊息", queued=True)
        busy_receipt = busy.get("result") or {}
        print("queued while busy ->", busy_receipt.get("status"), busy_receipt.get("admission_id") or "")
        if busy_receipt.get("status") != "queued":
            print("FAIL: a busy queued submit was not queued:", json.dumps(busy, ensure_ascii=False))
            failures += 1
        if busy_receipt.get("admission_id"):
            print("FAIL: the busy path answered an admission id; the real gateway does not")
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
