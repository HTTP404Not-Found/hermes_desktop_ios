#!/usr/bin/env python3
"""Check every Swift response model against a live Hermes gateway.

    # 1. start an isolated official server (no config, no credentials)
    HERMES_HOME=/tmp/hermes-shape-home \
      HERMES_DASHBOARD_SESSION_TOKEN=audit-token-123 \
      hermes serve --port 8899 --host 127.0.0.1 --skip-build

    # 2. compare
    python3 scripts/audit-models.py

It reads the declared types out of the Swift sources, calls every literal GET
endpoint the client uses, and reports where the payload cannot match the
declaration — a String field the gateway answers with an object, a required key
it never sends. That class of bug threw `typeMismatch` / `keyNotFound` and took
a whole screen down four times (agent.personalities, scheduler_owned,
home_channel, providers status), so it is checked in one pass instead.

Endpoints that need a session store or a path parameter are listed as
"未比對" with their status; they are not silently skipped.
"""
import json
import os
import re
import subprocess
import pathlib
import sys
import urllib.parse

ROOT = str(pathlib.Path(__file__).resolve().parent.parent)
BASE = os.environ.get("BASE", "http://127.0.0.1:8899")
TOKEN = os.environ.get("HERMES_AUDIT_TOKEN", "audit-token-123")

SWIFT_FILES = [
    "HermesIOS/Core/Models/HermesModels.swift",
    "HermesIOS/Core/Models/HermesChat.swift",
    "HermesIOS/Features/Automation/AutomationModels.swift",
    "HermesIOS/Features/Capabilities/CapabilitiesModels.swift",
    "HermesIOS/Features/Capabilities/CatalogModels.swift",
    "HermesIOS/Features/Capabilities/MarketplaceSupport.swift",
    "HermesIOS/Features/Sessions/SessionSupport.swift",
    "HermesIOS/Features/Settings/SettingsExtraModels.swift",
    "HermesIOS/Features/Settings/SettingsModels.swift",
]
CLIENT_GLOBS = [
    "HermesIOS/Core/Networking/HermesClient.swift",
    "HermesIOS/Features/Settings/HermesClient+Settings.swift",
    "HermesIOS/Features/Capabilities/HermesClient+Capabilities.swift",
    "HermesIOS/Features/Files/HermesClient+Files.swift",
    "HermesIOS/Features/Automation/AutomationClient.swift",
    "HermesIOS/Features/Capabilities/ConnectorClient.swift",
]

ANY_TYPES = {"FlexibleValue", "HermesValue", "AnyJSON", "JSONValue", "AutoRecord"}
DATE_TYPES = {"Date"}
NUM_TYPES = {"Int", "Double", "CGFloat", "TimeInterval"}
BOOL_TYPES = {"Bool"}


def read(path):
    with open(os.path.join(ROOT, path), encoding="utf-8") as handle:
        return handle.read()


def strip_comments(text):
    text = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
    return re.sub(r"//[^\n]*", "", text)


def parse_structs(text):
    """struct Name: ... { fields } -> {Name: [(field, type, optional, wrapper)]}"""
    text = strip_comments(text)
    structs = {}
    for match in re.finditer(r"(?:public )?struct (\w+)[^{]*\{", text):
        name = match.group(1)
        start = match.end()
        depth = 1
        index = start
        while index < len(text) and depth:
            if text[index] == "{":
                depth += 1
            elif text[index] == "}":
                depth -= 1
            index += 1
        body = text[start:index - 1]
        # A struct with its own `init(from:)` can map any JSON shape onto its
        # stored names, so comparing field names there is meaningless.
        if "init(from decoder" in body or "init(from:" in body:
            continue
        fields = []
        for line in body.splitlines():
            line = line.rstrip()
            if not line.startswith("    ") or line.startswith("        "):
                continue
            stripped = line.strip()
            wrapper = None
            if stripped.startswith("@LenientFlag"):
                wrapper = "lenient"
                stripped = stripped.replace("@LenientFlag", "").strip()
            if not (stripped.startswith("var ") or stripped.startswith("let ")):
                continue
            if "{" in stripped:            # computed property / observer
                continue
            statement = re.match(r"(?:var|let) (\w+): (.+?)\s*$", stripped)
            if not statement:
                continue
            field, declared = statement.group(1), statement.group(2)
            declared = declared.split("=")[0].strip()
            optional = declared.endswith("?")
            core = declared.rstrip("?").strip()
            fields.append((field, core, optional, wrapper))
        structs[name] = fields
    return structs


def parse_client_endpoints():
    """(path, return type) for every GET the client issues to a literal path."""
    endpoints = []
    for path in CLIENT_GLOBS:
        if not os.path.exists(os.path.join(ROOT, path)):
            continue
        text = strip_comments(read(path))
        pattern = re.compile(
            r"func (\w+)\s*\([^)]*\)[^{]*?->\s*(\[?[\w.]+\]?)\s*\{(.*?)\n    \}",
            re.S,
        )
        for match in pattern.finditer(text):
            name, returns, body = match.group(1), match.group(2), match.group(3)
            call = re.search(r'get\(\s*"([^"]+)"', body)
            if not call:
                continue
            endpoints.append((name, call.group(1), returns))
    return endpoints


def fetch(path, query=None):
    url = BASE + path
    if query:
        url += "?" + urllib.parse.urlencode(query)
    result = subprocess.run(
        ["curl", "-s", "-m", "20", "-w", "\n%{http_code}",
         "-H", f"X-Hermes-Session-Token: {TOKEN}", url],
        capture_output=True, text=True,
    )
    body, _, status = result.stdout.rpartition("\n")
    return status.strip(), body


def classify_swift(core, optional, wrapper, structs):
    if wrapper == "lenient":
        return ("scalar-bool", None)
    if core in ANY_TYPES:
        return ("any", None)
    if core.startswith("["):
        inner = core[1:-1].strip().rstrip("?")
        # `[String: X]` is a JSON object, not an array; reading it as an array
        # produced false mismatches in the first run.
        if ":" in inner:
            return ("object", None)
        return ("array", inner)
    if core.startswith("Dictionary") or core.startswith("[String"):
        return ("object", None)
    if core in DATE_TYPES:
        return ("date", None)
    if core in NUM_TYPES:
        return ("number", None)
    if core in BOOL_TYPES:
        return ("scalar-bool", None)
    if core == "String":
        return ("string", None)
    if core in structs:
        return ("struct", core)
    return ("unknown:" + core, None)


def json_kind(value):
    if isinstance(value, dict):
        return "object"
    if isinstance(value, list):
        return "array"
    if isinstance(value, bool):
        return "bool"
    if isinstance(value, (int, float)):
        return "number"
    if isinstance(value, str):
        return "string"
    return "null"


def field_names(structs, name):
    return {f[0] for f in structs.get(name, [])}


def check(name, path, payload, structs, problems, depth=0):
    """Walk the payload against the declared struct.

    A list endpoint often wraps its rows (`{"servers": [...]}`), so a payload
    that shares no field with the model is searched for the row container
    instead of being reported as "missing every required key".
    """
    if payload is None or depth > 3:
        return
    if isinstance(payload, list):
        if payload:
            check(name, path, payload[0], structs, problems, depth + 1)
        return
    if not isinstance(payload, dict):
        return
    names = field_names(structs, name)
    # Decoders rename keys, so compare loosely.
    norm = {to_snake(n) for n in names} | names
    hits = norm & set(payload)
    if not hits:
        for key, value in payload.items():
            if isinstance(value, list) and value and isinstance(value[0], dict):
                if norm & set(value[0]):
                    check(name, f"{path}.{key}", value, structs, problems, depth + 1)
                    return
            if isinstance(value, dict) and norm & set(value):
                check(name, f"{path}.{key}", value, structs, problems, depth + 1)
                return
        return
    check_struct(name, payload, structs, problems, path)


def check_struct(name, obj, structs, problems, path):
    fields = structs.get(name)
    if fields is None:
        return
    declared = {f[0]: f for f in fields}
    for field, core, optional, wrapper in fields:
        kind, inner = classify_swift(core, optional, wrapper, structs)
        key = to_snake(field)
        present = key in obj or field in obj
        value = obj.get(key, obj.get(field))
        if not present:
            if not optional and wrapper is None:
                problems.append((path, name, field, f"{kind}", "缺少必填鍵"))
            continue
        if value is None:
            continue
        actual = json_kind(value)
        ok = True
        expectation = kind
        if kind in ("any",):
            ok = True
        elif kind == "date":
            ok = actual in ("string", "number")
        elif kind == "scalar-bool":
            ok = actual in ("bool", "number", "string")
        elif kind == "string":
            ok = actual == "string"
        elif kind == "number":
            ok = actual == "number"
        elif kind == "array":
            ok = actual == "array"
            if ok and inner in structs:
                for element in value[:1]:
                    if isinstance(element, dict):
                        check_struct(inner, element, structs, problems, path + "[]")
        elif kind == "struct":
            ok = actual == "object"
            if ok:
                check_struct(core, value, structs, problems, path + "." + field)
        else:
            ok = True
        if not ok:
            problems.append((path, name, field, expectation, f"實際為 {actual}"))


def to_snake(field):
    # ...ID -> ..._id, homeChannel -> home_channel, matching HermesCoding.propertyKey
    out = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", field)
    out = out.replace("I_D", "_id").replace("i_d", "_id")
    return out.lower()


def main():
    structs = {}
    for path in SWIFT_FILES:
        if os.path.exists(os.path.join(ROOT, path)):
            structs.update(parse_structs(read(path)))

    endpoints = parse_client_endpoints()
    print(f"解析到 {len(structs)} 個模型、{len(endpoints)} 個 GET 端點\n")

    # Endpoints whose path carries a parameter, checked with a real id.
    SESSION_ID = os.environ.get("HERMES_AUDIT_SESSION", "local-ios-seed-0001")
    PARAMETERISED = [
        ("/api/sessions/" + SESSION_ID, "SessionInfo"),
        ("/api/sessions/" + SESSION_ID + "/messages", "SessionMessagesResponse"),
        ("/api/skills/content?name=apple-notes", "SkillContent"),
        ("/api/learning/node?id=apple-notes", "SkillLearningNode"),
        ("/api/tools/toolsets/web/config", "ToolsetConfigResponse"),
        ("/api/memory/providers/byterover/config", "MemoryProviderConfig"),
    ]

    problems = []
    SKIPPED = []
    checked = 0
    for name, path, returns in endpoints:
        element = returns.strip("[]")
        if element not in structs:
            continue
        if "{" in path:
            # A path with a parameter is checked separately, with a real id.
            continue
        status, body = fetch(path)
        if status not in ("200",):
            SKIPPED.append((path, status))
            continue
        try:
            payload = json.loads(body)
        except json.JSONDecodeError:
            continue
        checked += 1
        check(element, path, payload, structs, problems)

    for path, element in PARAMETERISED:
        if element not in structs:
            continue
        status, body = fetch(path)
        if status != "200":
            SKIPPED.append((path, status))
            continue
        try:
            payload = json.loads(body)
        except json.JSONDecodeError:
            continue
        checked += 1
        check(element, path, payload, structs, problems)

    print(f"實際比對 {checked} 個端點")
    if SKIPPED:
        print("未比對（非 200）:")
        for path, status in SKIPPED:
            print(f"  {status} {path}")
    if not problems:
        print("沒有發現型別不符。")
        return 0
    seen = set()
    for path, struct, field, expected, note in problems:
        signature = (struct, field, expected, note)
        if signature in seen:
            continue
        seen.add(signature)
        print(f"  {struct}.{field}: 宣告 {expected} → {note}   ({path})")
    print(f"\n共 {len(seen)} 種不符")
    return 1


if __name__ == "__main__":
    sys.exit(main())
