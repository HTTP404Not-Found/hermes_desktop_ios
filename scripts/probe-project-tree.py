#!/usr/bin/env python3
"""Check the project tree contract: the route, its wire shape and the phone's
own models reading it.

The phone reads the tree from GET /api/profiles/projects/tree
(hermes_cli/web_routers/profiles.py::get_profiles_projects_tree), which the
gateway builds with the builder the desktop reads over its socket
(tui_gateway/project_tree.py::build_tree). The wire keys are the gateway's
camelCase ones -- "sessionCount", "totalCostUsd", "previewSessions" -- and the
phone's decoder leaves a camelCase key alone, so the spelling has to be
exact. "active_id" and "scoped_session_ids" are snake case and reach the
models' "activeID" and "scopedSessionIds" through the conversion.

The last step compiles the phone's own models (HermesModels.swift and
ProjectTreeModels.swift) for the host and decodes the captured payload with
them, so the wire shape and the models are checked against each other.

    python3 scripts/probe-project-tree.py

Starts the mock gateway on a free port and drives the route.
"""
import json
import os
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# The keys the gateway writes (project_tree.py::_project_node).
PROJECT_KEYS = {
    "id", "label", "path", "color", "icon", "isAuto", "isNoProject",
    "sessionCount", "lastActive", "totalTokens", "totalCostUsd",
    "repos", "previewSessions", "sessionIds",
}
# The keys of one folder (project_tree.py::_repo_node).
REPO_KEYS = {"id", "label", "path", "groups", "sessionCount"}
# The keys of one lane (project_tree.py::_LANE_FIELDS).
LANE_KEYS = {"id", "label", "path", "isMain", "isKanban", "isGit", "sessions", "sessionCount"}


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


def decode_with_the_models(payload: dict) -> int:
    """Decode the payload with the phone's own models, compiled for the host.

    The models are the app's files: HermesModels.swift carries the decoder
    and the conversation row, ProjectTreeModels.swift the tree. The probe
    supplies the few types those two files name but do not define.
    """
    toolchain = "/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc"
    sdk = "/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
    if not os.path.exists(toolchain) or not os.path.isdir(sdk):
        print("SKIP: no host toolchain, the models were not read")
        return 0
    out_dir = os.path.join(ROOT, "build", "probe")
    os.makedirs(out_dir, exist_ok=True)
    binary = os.path.join(out_dir, "project-tree-decode")
    payload_path = os.path.join(out_dir, "project-tree.json")
    with open(payload_path, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, ensure_ascii=False)
    sources = [
        os.path.join(ROOT, "scripts", "probe-project-tree-decode.swift"),
        os.path.join(ROOT, "HermesIOS", "Core", "Models", "HermesModels.swift"),
        os.path.join(ROOT, "HermesIOS", "Features", "Sessions", "ProjectTreeModels.swift"),
    ]
    failures = 0
    for target in ("arm64-apple-macosx26.0", "arm64-apple-macosx15.0",
                   "arm64-apple-macosx14.0", "arm64-apple-macosx13.0"):
        build = subprocess.run(
            [toolchain, "-sdk", sdk, "-target", target, "-o", binary] + sources,
            capture_output=True, text=True)
        if build.returncode == 0:
            break
        errors = [line for line in build.stderr.splitlines()
                  if "error:" in line and "Rename failed" not in line]
        if target.endswith("13.0"):
            print("FAIL: the models did not compile for the host")
            for line in errors[:5]:
                print("   ", line)
            return 1
    run = subprocess.run([binary, payload_path], capture_output=True, text=True)
    for line in run.stdout.splitlines():
        print("   ", line)
    return run.returncode


def probe(port: int) -> int:
    failures = 0
    base = f"http://127.0.0.1:{port}"

    # 1. The route answers with the payload the gateway builds.
    status, body = http("GET", base + "/api/profiles/projects/tree?preview_limit=3")
    print("tree ->", status, sorted(body.keys()))
    if status != 200:
        print("FAIL: the tree route did not answer")
        return 1
    for key in ("projects", "active_id", "scoped_session_ids"):
        if key not in body:
            print("FAIL: the payload has no", key)
            failures += 1

    projects = body.get("projects") or []
    print("projects ->", [(row.get("id"), row.get("sessionCount")) for row in projects])
    if not projects:
        print("FAIL: the tree carried no project")
        failures += 1

    # 2. Every project carries exactly the keys the gateway writes.
    for project in projects:
        if set(project.keys()) != PROJECT_KEYS:
            print("FAIL: the project keys drifted:", sorted(project.keys()))
            failures += 1
            break

    # 3. The spend's spelling: the phone's decoder leaves a camelCase key
    #    alone, so "totalCostUsd" has to be exactly this.
    for project in projects:
        if "totalCostUSD" in project or "total_cost_usd" in project:
            print("FAIL: the spend key is spelled wrong:", sorted(project.keys()))
            failures += 1
            break

    # 4. The folders and their lanes.
    for project in projects:
        for repo in project.get("repos") or []:
            if set(repo.keys()) != REPO_KEYS:
                print("FAIL: the folder keys drifted:", sorted(repo.keys()))
                failures += 1
            for lane in repo.get("groups") or []:
                if not set(lane.keys()) <= LANE_KEYS:
                    print("FAIL: the lane keys drifted:", sorted(lane.keys()))
                    failures += 1

    # 5. A branch checkout is "<root>::branch::<branch>".
    main_lane = None
    for project in projects:
        for repo in project.get("repos") or []:
            for lane in repo.get("groups") or []:
                if lane.get("isMain"):
                    main_lane = lane
    print("main lane ->", (main_lane or {}).get("id"))
    if not main_lane or "::branch::" not in (main_lane.get("id") or ""):
        print("FAIL: the branch checkout's lane id is wrong")
        failures += 1

    # 6. The activity stamp is a number of seconds, not a string.
    for project in projects:
        if not isinstance(project.get("lastActive"), (int, float)):
            print("FAIL: the activity stamp is not a number:", project.get("lastActive"))
            failures += 1
            break

    # 7. The preview holds whole conversation rows.
    stored = next((row for row in projects if row.get("id") == "proj-hermes-ios"), None)
    if stored is None:
        print("FAIL: the stored project did not come back")
        failures += 1
    else:
        preview = stored.get("previewSessions") or []
        print("stored ->", stored.get("label"), stored.get("sessionCount"),
              stored.get("sessionIds"), [row.get("id") for row in preview])
        if not preview or "cwd" not in preview[0]:
            print("FAIL: the preview is not a conversation row")
            failures += 1
        if stored.get("sessionCount") != len(stored.get("sessionIds") or []):
            print("FAIL: the count and the owner set disagree")
            failures += 1

    # 8. A folder with no conversation still shows up.
    empty = next((row for row in projects if row.get("id") == "proj-docs"), None)
    if empty is None or not any(repo.get("sessionCount") == 0
                                for repo in empty.get("repos") or []):
        print("FAIL: the empty folder did not come back")
        failures += 1

    # 9. An archived project and an archived conversation stay out.
    if any(row.get("id") == "proj-archived" for row in projects):
        print("FAIL: the archived project came back")
        failures += 1
    for project in projects:
        if "sess-archive" in (project.get("sessionIds") or []):
            print("FAIL: the archived conversation came back")
            failures += 1

    # 10. The leftovers get a project of their own, and the newest one is first.
    if not any(row.get("isAuto") is True for row in projects):
        print("FAIL: the automatic project did not come back")
        failures += 1
    stamps = [row.get("lastActive") or 0 for row in projects]
    if stamps != sorted(stamps, reverse=True):
        print("FAIL: the projects are not ordered by activity:", stamps)
        failures += 1

    # 11. The phone's own models read the payload.
    print("decoding with the phone's models:")
    failures += decode_with_the_models(body)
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
        failures = probe(port)
    finally:
        proc.terminate()
        proc.wait(timeout=5)
    print("failures:", failures)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
