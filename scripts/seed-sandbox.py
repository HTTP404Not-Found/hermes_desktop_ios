#!/usr/bin/env python3
"""Seed the sandbox gateway with real sessions and messages.

The empty sandbox answers `/api/sessions` with `{"sessions": []}`, which tells
the app nothing about whether it can decode a session row or a message row.
These are written through the gateway's own persistence API, so the rows are
exactly what a real deployment stores — including the integer message ids that
a `String?` declaration cannot decode.
"""
import os
import sys

REPO = "/Users/wai/Documents/hermes_ios/.reference/hermes-agent"
sys.path.insert(0, REPO)

from persistence.conversation.messages import NewMessage  # noqa: E402
from persistence.conversation.sessions import NewSession  # noqa: E402
from persistence_assembly import open_persistence, profile_scope  # noqa: E402

HOME = os.environ.get("HERMES_HOME", "/tmp/hermes-shape-home")
CWD = os.environ.get("SEED_CWD", REPO)


def main() -> int:
    with open_persistence(profile_scope(home=HOME)) as store:
        session_id = store.sessions.create(
            NewSession(
                session_id="local-ios-seed-0001",
                source="local",
                model="claude-sonnet-4-5",
                cwd=CWD,
                display_name="把 Hermes desktop 移植到 iOS",
                profile_name=None,
            )
        )
        print("session:", session_id)

        rows = [
            ("user", "解釋這個專案的架構", None),
            ("assistant", "這是一個 Electron + React 的桌面 App，我正在把它移植成原生 iOS App。", None),
            ("user", "找出記憶體洩漏的來源", None),
            ("assistant", "主要 suspect 在訊息訂閱與 socket 監聽器，兩者都沒有在離開畫面時取消。", None),
        ]
        for index, (role, content, tool) in enumerate(rows):
            store.messages.append(
                session_id,
                NewMessage(
                    role=role,
                    content=content,
                    timestamp=1_700_000_000 + index * 60,
                ),
            )
        print("messages:", len(rows))

        detail = store.sessions.get(session_id)
        wire = detail.as_session_row()
        print("row keys:", sorted(wire)[:12])
        print("has scheduler_owned:", "scheduler_owned" in wire)
    return 0


if __name__ == "__main__":
    sys.exit(main())
