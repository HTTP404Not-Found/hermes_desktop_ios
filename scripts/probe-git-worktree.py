#!/usr/bin/env python3
"""Check the worktree contract: the branch and tree lists, the add, the
switch and the removal.

The desktop's worktree actions all run on the gateway over REST
(`/api/git/*`), never over the socket: hermes_cli/web_routers/git.py wraps
hermes_cli/web_git.py. Two of the request bodies are camelCase
(`worktreePath`, `existingBranch`), which is why the phone sends them as a
raw dictionary — the shared encoder turns a model's keys into snake case
but leaves a dictionary's keys alone.

    python3 scripts/probe-git-worktree.py

Starts the mock gateway on a free port and drives the six routes.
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
REPO = "/Users/you/Documents/hermes_ios"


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


def probe(port: int) -> int:
    failures = 0
    base = f"http://127.0.0.1:{port}"

    # 1. The branch list: the gateway's own camelCase keys.
    status, body = http("GET", base + "/api/git/branches?path=" + REPO)
    branches = body.get("branches") or []
    print("branches ->", status, [row.get("name") for row in branches])
    if status != 200 or not branches:
        print("FAIL: the branch list came back empty")
        failures += 1
    else:
        expected = {"name", "checkedOut", "isDefault", "isRemote", "worktreePath"}
        missing = expected - set(branches[0])
        if missing:
            print("FAIL: the branch rows are missing", sorted(missing))
            failures += 1

    # 2. The base branches a new worktree can be based on.
    status, body = http("GET", base + "/api/git/base-branches?path=" + REPO)
    base_branches = body.get("branches") or []
    print("base branches ->", status, [row.get("name") for row in base_branches])
    if status != 200 or not base_branches:
        print("FAIL: the base branch list came back empty")
        failures += 1
    elif not any(row.get("isDefault") for row in base_branches):
        print("FAIL: no base branch is marked as the default")
        failures += 1

    # 3. The trees, the main one first.
    status, body = http("GET", base + "/api/git/worktrees?path=" + REPO)
    trees = body.get("worktrees") or []
    print("worktrees ->", status, len(trees))
    if status != 200 or not trees:
        print("FAIL: the worktree list came back empty")
        failures += 1
    elif not trees[0].get("isMain"):
        print("FAIL: the first tree is not the main checkout")
        failures += 1

    # 4. The switch moves the repository's own working directory.
    status, body = http("POST", base + "/api/git/branch/switch",
                        {"path": REPO, "branch": "feature/login"})
    print("switch ->", status, body.get("branch"))
    if status != 200 or body.get("branch") != "feature/login":
        print("FAIL: the branch switch did not take")
        failures += 1
    _, listing = http("GET", base + "/api/git/worktrees?path=" + REPO)
    main_tree = next((row for row in listing.get("worktrees") or [] if row.get("isMain")), {})
    if main_tree.get("branch") != "feature/login":
        print("FAIL: the main tree did not move onto the branch")
        failures += 1

    # 5. A branch git does not know is refused.
    status, body = http("POST", base + "/api/git/branch/switch",
                        {"path": REPO, "branch": "nope"})
    print("switch to an unknown branch ->", status, body.get("detail"))
    if status != 400:
        print("FAIL: an unknown branch was accepted")
        failures += 1

    # 6. A new tree on a new branch.
    status, body = http("POST", base + "/api/git/worktree/add",
                        {"path": REPO, "name": "feature/notes",
                         "branch": "feature/notes", "base": "main"})
    created = body.get("path")
    print("add ->", status, created)
    if status != 200 or not created or body.get("repoRoot") != REPO:
        print("FAIL: the worktree was not created")
        failures += 1
    else:
        _, listing = http("GET", base + "/api/git/worktrees?path=" + REPO)
        rows = listing.get("worktrees") or []
        if not any(row.get("path") == created for row in rows):
            print("FAIL: the new tree is not in the listing")
            failures += 1
        _, branches_after = http("GET", base + "/api/git/branches?path=" + REPO)
        if not any(row.get("name") == "feature/notes"
                   for row in branches_after.get("branches") or []):
            print("FAIL: the new branch is not in the branch list")
            failures += 1

    # 7. The same branch twice is refused, the way git refuses it.
    status, body = http("POST", base + "/api/git/worktree/add",
                        {"path": REPO, "name": "feature/notes",
                         "branch": "feature/notes", "base": "main"})
    print("add the same branch again ->", status, body.get("detail"))
    if status != 400:
        print("FAIL: the same branch was accepted twice")
        failures += 1

    # 8. The removal needs the camelCase key: without it the body is invalid.
    status, body = http("POST", base + "/api/git/worktree/remove",
                        {"path": REPO, "force": False})
    print("remove without the tree path ->", status, body.get("detail"))
    if status != 400 or body.get("detail") != "invalid_params":
        print("FAIL: a removal without a tree path was accepted")
        failures += 1

    # 9. A locked tree refuses to go without --force, and says so.
    locked = REPO + "/.worktrees/locked"
    status, body = http("POST", base + "/api/git/worktree/remove",
                        {"path": REPO, "worktreePath": locked, "force": False})
    detail = body.get("detail") or ""
    print("remove a locked tree ->", status, detail)
    if status != 400 or "locked" not in detail:
        print("FAIL: a locked tree was removed without force")
        failures += 1

    # 10. The forced removal goes through and the tree is gone.
    status, body = http("POST", base + "/api/git/worktree/remove",
                        {"path": REPO, "worktreePath": locked, "force": True})
    print("force remove ->", status, body.get("removed"))
    if status != 200 or body.get("removed") != locked:
        print("FAIL: the forced removal did not take")
        failures += 1
    _, listing = http("GET", base + "/api/git/worktrees?path=" + REPO)
    if any(row.get("path") == locked for row in listing.get("worktrees") or []):
        print("FAIL: the removed tree is still listed")
        failures += 1

    # 11. The pull-request list: the gateway's own camelCase keys, and the
    # answer that says whether the machine could read them at all.
    status, body = http("POST", base + "/api/git/review/pr-list",
                        {"path": REPO, "branches": ["fix/reconnect-generation"],
                         "numbers": []})
    prs = body.get("prs") or []
    print("pr-list ->", status, body.get("ghReady"),
          [(row.get("number"), row.get("state")) for row in prs])
    if status != 200 or body.get("ghReady") is not True:
        print("FAIL: the pull-request list did not answer")
        failures += 1
    elif not prs:
        print("FAIL: the pull-request list came back empty")
        failures += 1
    else:
        expected = {"branch", "draft", "number", "state", "title", "url"}
        missing = expected - set(prs[0])
        if missing:
            print("FAIL: the pull-request rows are missing", sorted(missing))
            failures += 1
        elif prs[0].get("branch") != "fix/reconnect-generation":
            print("FAIL: the wrong branch came back")
            failures += 1

    # 12. Nothing to ask about: the gateway says it could not answer.
    status, body = http("POST", base + "/api/git/review/pr-list",
                        {"path": REPO, "branches": [], "numbers": []})
    print("pr-list with nothing to ask ->", status, body.get("ghReady"))
    if status != 200 or body.get("ghReady") is not False or body.get("prs"):
        print("FAIL: an empty question did not come back as \"not ready\"")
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
        failures = probe(port)
    finally:
        proc.terminate()
        proc.wait(timeout=5)
    print("failures:", failures)
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
