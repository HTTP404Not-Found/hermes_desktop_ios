#!/usr/bin/env python3
"""F4 model-switch end-to-end: REST model endpoints + WS config.set.

Covers the desktop ChatSurface's exact wire — config.set key=model on the
runtime session id — plus the create override, the confirm round-trip, and
the deferred pick that lands at the next turn start. The REST scope
contract is covered too: missing keys 422, invalid scope value 400, and
auxiliary assignment reassigning slots without touching main.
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

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PASS = 0
FAIL = 0


def check(name, cond, detail=""):
    global PASS, FAIL
    if cond:
        PASS += 1
        print("  ok  " + name)
    else:
        FAIL += 1
        print("  FAIL " + name + " " + str(detail))


def free_port():
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


def get(port, path):
    req = urllib.request.Request("http://127.0.0.1:%d%s" % (port, path))
    try:
        with urllib.request.urlopen(req, timeout=5) as r:
            return r.status, json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode() or "{}")


def post(port, path, body):
    data = json.dumps(body).encode()
    req = urllib.request.Request("http://127.0.0.1:%d%s" % (port, path), data=data,
                                 headers={"Content-Type": "application/json"}, method="POST")
    try:
        with urllib.request.urlopen(req, timeout=5) as r:
            return r.status, json.loads(r.read().decode())
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read().decode() or "{}")


async def ws_call(ws, rid, method, params, timeout=12):
    await ws.send(json.dumps({"jsonrpc": "2.0", "id": rid, "method": method, "params": params}))
    end = time.time() + timeout
    while True:
        remaining = end - time.time()
        if remaining <= 0:
            raise TimeoutError(method)
        raw = await asyncio.wait_for(ws.recv(), timeout=remaining)
        msg = json.loads(raw)
        if msg.get("id") == rid:
            return msg


async def main():
    port = free_port()
    env = dict(os.environ, MOCK_PORT=str(port))
    proc = subprocess.Popen([sys.executable, os.path.join(REPO, "scripts/mock-gateway.py")],
                            cwd=REPO, env=env,
                            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(50):
            try:
                status, _ = get(port, "/api/status")
                if status == 200:
                    break
            except Exception:
                pass
            time.sleep(0.1)
        else:
            print("mock did not start")
            return 1

        print("== REST ==")
        code, info = get(port, "/api/model/info")
        check("info 200", code == 200, code)
        check("info keys", bool(info.get("model")) and bool(info.get("provider"))
              and "auto_context_length" in info, str(info)[:120])
        code, opts = get(port, "/api/model/options")
        check("options 200", code == 200, code)
        providers = opts.get("providers") or []
        check("options providers >= 2", len(providers) >= 2, len(providers))
        anth = next((p for p in providers if p.get("slug") == "anthropic"), None)
        check("anthropic is_current initially", bool(anth) and anth.get("is_current") is True,
              str(anth)[:100])
        code, _ = post(port, "/api/model/set", {"scope": "main", "provider": "openai", "model": "gpt-5"})
        check("set main ok", code == 200, code)
        code, info2 = get(port, "/api/model/info")
        check("info reflects set", info2.get("provider") == "openai" and info2.get("model") == "gpt-5",
              str(info2)[:120])
        code, _ = post(port, "/api/model/set", {"provider": "openai", "model": "gpt-5"})
        check("set without scope 422", code == 422, code)
        code, _ = post(port, "/api/model/set", {"scope": "bogus", "provider": "openai", "model": "gpt-5"})
        check("bad scope value 400", code == 400, code)
        code, aux_set = post(port, "/api/model/set",
                             {"scope": "auxiliary", "provider": "nous", "model": "hermes-4-70b"})
        check("auxiliary without task 200", code == 200, (code, str(aux_set)[:120]))
        code, aux_get = get(port, "/api/model/auxiliary")
        tasks = aux_get.get("tasks") or []
        check("auxiliary reassigned all slots", code == 200 and len(tasks) == 3
              and all(t.get("provider") == "nous" and t.get("model") == "hermes-4-70b" for t in tasks),
              str(aux_get)[:160])
        code, info3 = get(port, "/api/model/info")
        check("main untouched by auxiliary", info3.get("provider") == "openai" and info3.get("model") == "gpt-5",
              str(info3)[:120])
        code, _ = post(port, "/api/model/set",
                       {"scope": "auxiliary", "task": "title", "provider": "openai", "model": "gpt-5"})
        check("named task set ok", code == 200, code)
        code, aux_get2 = get(port, "/api/model/auxiliary")
        tasks2 = {t.get("task"): t for t in (aux_get2.get("tasks") or [])}
        check("named task only changes its slot",
              tasks2.get("title", {}).get("provider") == "openai"
              and tasks2.get("summarize", {}).get("provider") == "nous"
              and tasks2.get("vision", {}).get("provider") == "nous",
              str(aux_get2)[:160])

        print("== WS config.set ==")
        import websockets
        async with websockets.connect("ws://127.0.0.1:%d/api/ws" % port) as ws:
            rid = 0

            async def call(method, params, **kw):
                nonlocal rid
                rid += 1
                return await ws_call(ws, rid, method, params, **kw)

            m = await call("session.resume", {"session_id": "sess-ios-port"})
            res = m.get("result") or {}
            runtime = res.get("session_id")
            check("resume gives runtime", bool(runtime), str(m)[:120])
            info_model = (res.get("info") or {}).get("model")
            check("resume info.model is the row's", info_model == "claude-sonnet-4-5", info_model)

            m = await call("config.set", {"session_id": runtime, "key": "model",
                                          "value": "gpt-5 --provider openai"})
            res = m.get("result") or {}
            check("switch envelope", res.get("key") == "model" and res.get("value") == "gpt-5"
                  and res.get("confirm_required") is False and res.get("scope") == "session",
                  str(res)[:160])
            m = await call("session.resume", {"session_id": runtime})
            info = (m.get("result") or {}).get("info") or {}
            check("switch landed on the session",
                  info.get("model") == "gpt-5" and info.get("provider") == "openai", str(info)[:120])

            m = await call("config.set", {"session_id": "sess-ios-port", "key": "model",
                                          "value": "gpt-5 --provider openai"})
            check("stored key refused 4001", (m.get("error") or {}).get("code") == 4001, str(m)[:120])
            m = await call("config.set", {"session_id": runtime, "key": "theme", "value": "dark"})
            check("unknown key 4002", (m.get("error") or {}).get("code") == 4002, str(m)[:120])
            m = await call("config.set", {"session_id": runtime, "key": "model", "value": ""})
            check("empty model 4002", (m.get("error") or {}).get("code") == 4002, str(m)[:120])

            m = await call("config.set", {"session_id": runtime, "key": "model",
                                          "value": "claude-opus-5 --provider anthropic"})
            res = m.get("result") or {}
            check("expensive asks confirm",
                  res.get("confirm_required") is True and bool(res.get("confirm_message")),
                  str(res)[:160])
            m = await call("session.resume", {"session_id": runtime})
            info = (m.get("result") or {}).get("info") or {}
            check("unconfirmed did not land", info.get("model") == "gpt-5", str(info)[:100])
            m = await call("config.set", {"session_id": runtime, "key": "model",
                                          "value": "claude-opus-5 --provider anthropic",
                                          "confirm_expensive_model": True})
            res = m.get("result") or {}
            check("confirmed switch applies", res.get("confirm_required") is False, str(res)[:160])
            m = await call("session.resume", {"session_id": runtime})
            info = (m.get("result") or {}).get("info") or {}
            check("expensive landed", info.get("model") == "claude-opus-5", str(info)[:100])

            m = await call("prompt.submit", {"session_id": runtime, "text": "測試延遲切換"})
            check("turn 1 streaming", (m.get("result") or {}).get("status") == "streaming", str(m)[:100])
            time.sleep(0.25)
            m = await call("config.set", {"session_id": runtime, "key": "model",
                                          "value": "llama3.1 --provider ollama"})
            res = m.get("result") or {}
            check("mid-turn pick deferred",
                  res.get("deferred") is True and res.get("value") == "llama3.1", str(res)[:160])
            time.sleep(3.0)
            m = await call("prompt.submit", {"session_id": runtime, "text": "第二回合"})
            check("turn 2 started", (m.get("result") or {}).get("status") == "streaming", str(m)[:100])
            time.sleep(1.0)
            m = await call("session.resume", {"session_id": runtime})
            info = (m.get("result") or {}).get("info") or {}
            check("deferred pick landed at next turn", info.get("model") == "llama3.1", str(info)[:100])

            m = await call("session.create", {"source": "desktop", "model": "gpt-6", "provider": "openai"})
            res = m.get("result") or {}
            check("create override in info", (res.get("info") or {}).get("model") == "gpt-6", str(res)[:140])
            stored2 = res.get("stored_session_id")
            runtime2 = res.get("session_id")
            m = await call("prompt.submit", {"session_id": runtime2, "text": "新對話測試"})
            check("new session turn", (m.get("result") or {}).get("status") == "streaming", str(m)[:100])
            m = await call("session.resume", {"session_id": stored2})
            info = (m.get("result") or {}).get("info") or {}
            check("row materialized with override",
                  info.get("model") == "gpt-6" and info.get("provider") == "openai", str(info)[:120])
    finally:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except Exception:
            proc.kill()

    print("")
    print("%d/%d" % (PASS, PASS + FAIL))
    return 0 if FAIL == 0 else 1


if __name__ == "__main__":
    sys.exit(asyncio.run(main()))
