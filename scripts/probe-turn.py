#!/usr/bin/env python3
"""Drive one real turn over the gateway socket and print what the server answers.

The mock gateway answers with the ids the app sends, so the app's session
identity was never exercised: it resumed the STORED session key, submitted the
turn under that same key, and sent a `submission_id` the contract does not
have. A real gateway keys its live sessions by the RUNTIME id it returns from
`session.create` / `session.resume`, answers every session-scoped RPC for any
other id with 4001, and refuses an unknown param with 4000 — so every turn the
app sent was refused before it ran.

    HERMES_HOME=/tmp/hermes-shape-home \
      HERMES_DASHBOARD_SESSION_TOKEN=audit-token-123 \
      hermes dashboard --port 8899 --host 127.0.0.1 --skip-build --no-open &

    python3 scripts/probe-turn.py                       # 127.0.0.1:8899
    python3 scripts/probe-turn.py --port 8899 --token audit-token-123

Needs the `websockets` package; the Hermes venv already has it.
"""
import argparse
import asyncio
import json
import sys
import uuid

import websockets


async def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=8899)
    parser.add_argument("--token", default="audit-token-123")
    parser.add_argument("--text", default="回報 OK")
    parser.add_argument("--wait", type=float, default=20.0, help="seconds to collect events after a submit")
    args = parser.parse_args()

    url = f"ws://{args.host}:{args.port}/api/ws?token={args.token}"
    events: list[dict] = []

    async with websockets.connect(url, subprotocols=["hermes-gateway-v1"]) as ws:
        next_id = 0

        def note(frame: dict) -> None:
            if frame.get("method") != "event":
                return
            params = frame.get("params") or {}
            events.append(params)
            payload = params.get("payload") if isinstance(params.get("payload"), dict) else {}
            shown = {k: payload[k] for k in ("text", "status", "error", "failure_reason", "tool_id", "name")
                     if k in payload}
            print(f"  event {params.get('type'):<18} session_id={params.get('session_id')!r} {json.dumps(shown, ensure_ascii=False)[:300]}")

        async def call(method: str, **params):
            nonlocal next_id
            next_id += 1
            rid = next_id
            await ws.send(json.dumps({"jsonrpc": "2.0", "id": rid, "method": method, "params": params}))
            while True:
                frame = json.loads(await ws.recv())
                if frame.get("id") == rid and ("result" in frame or "error" in frame):
                    return frame
                note(frame)

        async def drain(seconds: float) -> None:
            loop = asyncio.get_running_loop()
            deadline = loop.time() + seconds
            while loop.time() < deadline:
                try:
                    frame = json.loads(await asyncio.wait_for(ws.recv(), timeout=deadline - loop.time()))
                except (asyncio.TimeoutError, TimeoutError):
                    break
                note(frame)
                if frame.get("method") == "event" and (frame.get("params") or {}).get("type") == "message.complete":
                    break

        def show(label: str, frame: dict) -> dict:
            if "error" in frame:
                print(f"{label}: ERROR {json.dumps(frame['error'], ensure_ascii=False)[:300]}")
                return {}
            print(f"{label}: {json.dumps(frame['result'], ensure_ascii=False)[:300]}")
            return frame["result"]

        print("client.capabilities:", json.dumps((await call("client.capabilities", server_requests=True)).get("result"))[:200])

        created = show("session.create", await call("session.create", source="desktop"))
        if not created:
            return 1
        runtime_id, stored_id = created["session_id"], created["stored_session_id"]
        print(f"  -> session_id={runtime_id!r} stored_session_id={stored_id!r}")

        # What the app used to send. A real gateway refuses both.
        show("prompt.submit(stored key, submission_id)",
             await call("prompt.submit", session_id=stored_id, text=args.text, submission_id=str(uuid.uuid4())))
        show("prompt.submit(runtime id, submission_id)",
             await call("prompt.submit", session_id=runtime_id, text=args.text, submission_id=str(uuid.uuid4())))

        show("prompt.submit(runtime id) [new chat]", await call("prompt.submit", session_id=runtime_id, text=args.text))
        await drain(args.wait)

        resumed = show("session.resume(stored key)",
                       await call("session.resume", session_id=stored_id, defer_history=True, omit_messages=True))
        if resumed:
            print(f"  -> session_id={resumed.get('session_id')!r} session_key={resumed.get('session_key')!r} "
                  f"stored_session_id={resumed.get('stored_session_id')!r} status={resumed.get('status')!r}")
            show("prompt.submit(resumed runtime id)", await call("prompt.submit", session_id=resumed["session_id"], text=args.text))
            await drain(args.wait)

        for label, sid in (("stored key", stored_id), ("runtime id", runtime_id)):
            show(f"session.interrupt({label})", await call("session.interrupt", session_id=sid))

        print("events:", [e.get("type") for e in events])
    return 0


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
