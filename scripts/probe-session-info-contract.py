#!/usr/bin/env python3
"""Source-level contract check for the session.info / YOLO wiring (G1).

The host cannot compile HermesGatewaySocket.mapEvent in isolation —
HermesChat.swift reaches into DesignSystem (Primitive) and other model files
that pull the whole app in — so this probe checks the wiring at the source
level instead. The contract is pinned below from the gateway source
(tui_gateway/server.py::_session_info and _emit_session_info, audited
2026-12-13): the event pushes {"yolo": bool, "approval_mode": str,
"stored_session_id": str, "model": str, "provider": str,
"reasoning_effort": str, "reasoning_effort_wire": str}, and the
config.set yolo write answers {"value": "1"|"0"}
(tui_gateway/methods_config_set.py::_set_yolo); the per-session
thinking level writes through the same method with key "reasoning"
(methods_config_set.py::_set_reasoning).

This is not a runtime probe: it catches key-name typos and regressions in
the phone's source, not behavior on a device (that still needs verify-ui.sh).

    python3 scripts/probe-session-info-contract.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOCKET = ROOT / "HermesIOS/Core/Networking/HermesGatewaySocket.swift"
STORE = ROOT / "HermesIOS/Core/State/HermesStore.swift"
CHAT = ROOT / "HermesIOS/Core/Models/HermesChat.swift"

# The contract, pinned from the gateway source (see the module docstring).
EVENT_KEYS = [
    "yolo", "approval_mode", "stored_session_id",
    "model", "provider", "reasoning_effort", "reasoning_effort_wire",
]

failures = 0


def check(name: str, ok: bool) -> None:
    global failures
    print(("ok   " if ok else "FAIL ") + name)
    if not ok:
        failures += 1


socket_src = SOCKET.read_text(encoding="utf-8")
store_src = STORE.read_text(encoding="utf-8")
chat_src = CHAT.read_text(encoding="utf-8")

# 1. The socket's session.info case reads exactly the contract's keys.
case = re.search(r'case "session\.info":(.*?)default:', socket_src, re.S)
check("the socket maps session.info", case is not None)
if case:
    body = case.group(1)
    for key in EVENT_KEYS:
        check('the socket reads payload["' + key + '"]', ('payload["' + key + '"]') in body)
    check("the case maps to the .sessionInfo event", ".sessionInfo(" in body)

# 2. The event case carries the fields the store reads: the original four
#    plus the live model pair and the reasoning level (2026-12-13).
check(
    "the event case declares generation/yolo/approvalMode/sessionID",
    re.search(
        r"case sessionInfo\(\s*generation: Int\?, yolo: Bool\?, approvalMode: String\?, sessionID: String\?,",
        chat_src,
    )
    is not None,
)
check(
    "the event case carries model/provider/reasoningEffort/reasoningEffortWire",
    re.search(
        r"model: String\? = nil, provider: String\? = nil,\s*reasoningEffort: String\? = nil, reasoningEffortWire: String\? = nil",
        chat_src,
    )
    is not None,
)

# 3. The store attributes the event to the stored id the gateway named, not
#    blindly to whatever conversation happens to be open.
check("the store reads the reported id", "reportedID" in store_src)
check(
    "the store prefers the reported id over the open session",
    re.search(r"reportedID\?\.isEmpty == false\) \? reportedID!", store_src) is not None,
)

# 3b. The store keeps the live model pair and the reasoning level per
#     conversation, and the thinking-level write is the session-scoped
#     config.set with key "reasoning" (the desktop's composer pill).
check("the store keeps sessionLiveModels/sessionLiveReasoning",
      "sessionLiveModels" in store_src and "sessionLiveReasoning" in store_src)
check(
    "the reasoning write is config.set key reasoning on the runtime session",
    re.search(
        r'socket\.call\("config\.set", params: \[\s*"session_id": \.string\(runtime\),\s*"key": \.string\("reasoning"\),',
        store_src,
    )
    is not None,
)

# 4. The YOLO write is the session-scoped config.set, and its answer is the
#    gateway's {value: "1"|"0"}.
check(
    "the YOLO write is config.set key yolo on the runtime session",
    re.search(
        r'socket\.call\("config\.set", params: \[\s*"session_id": \.string\(runtime\),\s*"key": \.string\("yolo"\),',
        store_src,
    )
    is not None,
)
check('the YOLO answer reads result.object?["value"]?.string',
      'result.object?["value"]?.string' in store_src)

print("failures:", failures)
sys.exit(0 if failures == 0 else 1)
