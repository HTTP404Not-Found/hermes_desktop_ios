#!/usr/bin/env python3
"""A stand-in Hermes gateway for driving the iOS app without a real backend.

Every payload mirrors the shape the real gateway returns (checked against
`hermes_cli/web_routers/*` and `apps/shared/src/gateway-contract.generated.ts`),
so a screen that renders against this fixture renders against the real contract.
Mutations really change the in-memory state, so a toggle or a rename survives a
refresh the way it does against the gateway.

An unknown path answers 404 and is logged, which is how a missing fixture is
discovered.

    python3 scripts/mock-gateway.py                 # 127.0.0.1:8787
    MOCK_PORT=9000 python3 scripts/mock-gateway.py

The socket speaks the subset of JSON-RPC the app uses. Prompts steer it:

    "核准"      -> an approval server request (string id, method `approval`)
    "事件核准"  -> a canonical `approval.request` event keyed by `prompt_id`
    "澄清"      -> a clarify server request
    "事件澄清"  -> a canonical `clarify.request` event
    "失敗"      -> the turn ends with `message.complete {status: error}`
"""
import base64
import gzip
import hashlib
import json
import os
import re
import struct
import sys
import threading
import time
import uuid
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, unquote, urlparse

PORT = int(os.environ.get("MOCK_PORT", "8787"))
# MOCK_AUTH=1 makes the mock behave like a gateway exposed on the network: the
# status endpoint advertises a sign-in, every scoped call needs a bearer, and the
# native PKCE flow is served so the app's login can be exercised end to end.
AUTH_ON = os.environ.get("MOCK_AUTH") == "1"
# Some gateways answer session flags as 0/1 instead of true/false; the app has to
# cope with both, so the mock can reproduce it.
NUMERIC_FLAGS = os.environ.get("MOCK_NUMERIC_FLAGS") == "1"
# A real 0.21.7 gateway leaves out a session flag it never set — `sessions[0]`
# on hermes.hwyuan.uk has no `scheduler_owned` at all — so the mock can answer
# without those keys and the app must still decode the row.
SPARSE_FLAGS = os.environ.get("MOCK_SPARSE_FLAGS") == "1"
# A dead refresh token: /auth/native/refresh answers the gate's 401 the way a
# provider that rejected the RT does, so the app must sign out rather than
# keep retrying with a credential that will never work again.
DEAD_REFRESH = os.environ.get("MOCK_DEAD_REFRESH") == "1"
# A gateway whose bearer is rejected once while the refresh token still works:
# the app must recover instead of signing the user out. This is the case that
# made a working sign-in look like "the token never saved".
FLAKY_BEARER = os.environ.get("MOCK_FLAKY_BEARER") == "1"
# A gateway that does not stream: the reply arrives whole, in the completion.
WHOLE_REPLY = os.environ.get("MOCK_WHOLE_REPLY") == "1"
# MOCK_SUBAGENTS=1 makes the mock emit the gateway's subagent frames during a
# turn and answer the `subagent.list` roster RPC. It is opt-in: the block the
# frames raise sits above the composer, so leaving it on by default would move
# the controls the existing UI tests look for.
SUBAGENTS = os.environ.get("MOCK_SUBAGENTS") == "1"
#: The reply that mode delivers. Its own words, so a test can look for them
#: without matching anything the composer always shows.
WHOLE_REPLY_TEXT = "整段回覆：這是一次不串流的回答。"
# A gateway whose status does not advertise the gate but still refuses scoped
# calls — the app must fall back to the sign-in screen instead of showing 401s.
HIDE_AUTH = os.environ.get("MOCK_AUTH_HIDE") == "1"
HOST = os.environ.get("MOCK_HOST", "127.0.0.1")
NOW = datetime.now(timezone.utc)
LOCK = threading.RLock()


def iso(dt):
    return dt.isoformat().replace("+00:00", "Z")


def ago(**kwargs):
    return iso(NOW - timedelta(**kwargs))


def ahead(**kwargs):
    return iso(NOW + timedelta(**kwargs))


def now_iso():
    return iso(datetime.now(timezone.utc))


def _epoch(value):
    if value is None:
        return 0.0
    if isinstance(value, (int, float)):
        return float(value)
    try:
        return datetime.fromisoformat(str(value).replace("Z", "+00:00")).timestamp()
    except ValueError:
        return 0.0


def session_unread(row):
    """The store's rule (persistence sqlite session_unread): unread when
    activity postdates the ``last_read_at`` watermark; a NULL watermark is
    never-tracked and reads as read, 0 marks unread."""
    last_read = row.get("last_read_at")
    if last_read is None:
        return False
    last_active = row.get("last_active") or row.get("started_at")
    return _epoch(last_active or 0) > _epoch(last_read)


def refresh_unread_flags():
    """Recompute every row's derived ``unread`` flag before a listing reads
    it — the gateway stores the watermark, never the flag (no write on the
    message path).""" 
    with LOCK:
        for row in STATE["sessions"]:
            row["unread"] = session_unread(row)


# --------------------------------------------------------------------------- state


def make_session(sid, title, preview, cwd, branch, model, provider, last_active, **extra):
    row = {
        "id": sid,
        "title": title,
        "preview": preview,
        "cwd": cwd,
        "git_branch": branch,
        "git_repo_root": cwd,
        "project_id": None,
        "archived": False,
        "pinned": False,
        "hidden": False,
        "unread": False,
        "is_active": False,
        "scheduler_owned": False,
        "cron_execution_id": None,
        "parent_session_id": None,
        "message_count": 12,
        "tool_call_count": 7,
        "model": model,
        "provider": provider,
        "input_tokens": 18420,
        "output_tokens": 3910,
        "actual_cost_usd": 0.184,
        "started_at": ago(hours=3),
        "last_active": last_active,
        "last_read_at": None,
        "source": "desktop",
        "profile": "default",
        "is_default_profile": True,
    }
    row.update(extra)
    return row


STATE = {
    "model": {"provider": "anthropic", "model": "claude-sonnet-4-5"},
    # A session.create model override waiting for its lazy row, and a pick
    # stashed while the session was busy — the gateway keeps both the same
    # way (a create override, pending_model_switch until the next turn).
    "create_model_overrides": {},
    "pending_model_switch": {},
    # 輔助指派（標題／摘要／影像）持久化於此，設定頁與 GET 同源。
    "auxiliary_tasks": [
        {"task": "title", "label": "對話標題", "hint": "為新對話產生標題", "provider": "anthropic", "model": "claude-haiku-4-5"},
        {"task": "summarize", "label": "摘要", "hint": "壓縮舊訊息", "provider": "anthropic", "model": "claude-haiku-4-5"},
        {"task": "vision", "label": "影像", "hint": "處理附件圖片", "provider": None, "model": None, "inherit_from": "main"},
    ],
    # The subagent runs the mock announced, keyed by session: the roster RPC
    # reports them so the app's poll does not drop the live ones.
    "subagents": {},
    # Prompts the owner queued for the next turn, by session: the gateway's
    # own FIFO, which the composer queue feeds.
    "queued_prompts": {},
    # The stored projects (`projects.list`): what a conversation can be moved
    # into. Each carries its folders, like the gateway Project.to_dict.
    "projects": [
        {
            "id": "proj-hermes-ios",
            "slug": "hermes-ios",
            "name": "Hermes iOS",
            "description": "桌面版移植到 iPhone 的專案",
            "icon": None,
            "color": "#4C8DFF",
            "board_slug": None,
            "primary_path": "/Users/you/Documents/hermes_ios",
            "archived": False,
            "created_at": 1730000000.0,
            "folders": [
                {"path": "/Users/you/Documents/hermes_ios", "label": None,
                 "is_primary": True, "added_at": 1730000000.0},
            ],
        },
        {
            "id": "proj-docs",
            "slug": "docs",
            "name": "文件",
            "description": None,
            "icon": None,
            "color": "#E0913A",
            "board_slug": None,
            "primary_path": "/Users/you/Documents/notes",
            "archived": False,
            "created_at": 1731000000.0,
            "folders": [
                {"path": "/Users/you/Documents/notes", "label": None,
                 "is_primary": True, "added_at": 1731000000.0},
            ],
        },
        {
            "id": "proj-archived",
            "slug": "archived",
            "name": "封存的專案",
            "description": None,
            "icon": None,
            "color": None,
            "board_slug": None,
            "primary_path": "/Users/you/Documents/old",
            "archived": True,
            "created_at": 1720000000.0,
            "folders": [
                {"path": "/Users/you/Documents/old", "label": None,
                 "is_primary": True, "added_at": 1720000000.0},
            ],
        },
    ],
    "active_project_id": None,
    # The repository the worktree sheet acts on (`/api/git/*`). The keys are
    # the gateway's own camelCase ones: web_git.py answers `worktreePath`,
    # `isMain`, `checkedOut` and `isDefault`, and the phone reads them as they
    # are (the shared decoder leaves a camelCase key alone).
    # The pull requests of the repository's branches
    # (`/api/git/review/pr-list`, web_git.py::review_pr_list). The gateway
    # answers with its own camelCase keys and says whether the machine
    # holding the checkout could answer at all.
    "pull_requests": [
        {"branch": "fix/reconnect-generation", "number": 128, "state": "open",
         "draft": False, "title": "修正閘道器重連後的串流中斷",
         "url": "https://github.com/you/hermes/pull/128"},
    ],
    "git": {
        "repo": "/Users/you/Documents/hermes_ios",
        "branches": [
            {"name": "main", "checkedOut": True, "isDefault": True, "isRemote": False,
             "worktreePath": "/Users/you/Documents/hermes_ios"},
            {"name": "feature/login", "checkedOut": False, "isDefault": False, "isRemote": False,
             "worktreePath": None},
            {"name": "origin/main", "checkedOut": False, "isDefault": False, "isRemote": True,
             "worktreePath": None},
        ],
        "base_branches": [
            {"name": "main", "isRemote": False, "isDefault": True},
            {"name": "origin/main", "isRemote": True, "isDefault": False},
        ],
        "worktrees": [
            {"path": "/Users/you/Documents/hermes_ios", "branch": "main", "isMain": True,
             "detached": False, "locked": False},
            {"path": "/Users/you/Documents/hermes_ios/.worktrees/feature-login",
             "branch": "feature/login", "isMain": False, "detached": False, "locked": False},
            {"path": "/Users/you/Documents/hermes_ios/.worktrees/locked", "branch": "locked-branch",
             "isMain": False, "detached": False, "locked": True},
        ],
    },
    "sessions": [
        make_session(
            "sess-ios-port",
            "把 Hermes desktop 移植到 iOS",
            "已修掉 32 個編譯錯誤，現在在補能力與設定分頁。",
            "/Users/you/Documents/hermes_ios",
            "main",
            "claude-sonnet-4-5",
            "anthropic",
            ago(minutes=2),
            is_active=True,
            message_count=48,
            tool_call_count=31,
            input_tokens=412_880,
            output_tokens=38_210,
            actual_cost_usd=2.417,
        ),
        make_session(
            "sess-gateway",
            "修正閘道器重連後的串流中斷",
            "重連後 execution_generation 沒有更新，導致 session.interrupt 被拒絕。",
            "/Users/you/Projects/gateway",
            "fix/reconnect-generation",
            "gpt-5",
            "openai",
            ago(minutes=25),
            last_read_at=0.0,
            message_count=19,
        ),
        make_session(
            "sess-cron-digest",
            "每日晨間摘要",
            "例程執行完成：3 個專案有未提交變更。",
            "/Users/you/Projects",
            "main",
            "claude-sonnet-4-5",
            "anthropic",
            ago(hours=3),
            scheduler_owned=True,
            cron_execution_id="exec-7f31",
            source="cron",
            message_count=6,
        ),
        make_session(
            "sess-telegram",
            "Telegram 群組：部署通知",
            "已把部署結果送到 Telegram 群組。",
            "/Users/you/Projects/deploy",
            "main",
            "claude-sonnet-4-5",
            "anthropic",
            ago(hours=5),
            handoff_platform="telegram",
            handoff_state="delivered",
            source="messaging",
            message_count=9,
        ),
        make_session(
            "sess-design",
            "設計系統：Hermes Portal 配色",
            "品牌主藍 #0000F2，八個強調色與深淺底色對應表。",
            "/Users/you/Projects/portal",
            "main",
            "claude-opus-4-1",
            "anthropic",
            ago(days=1),
            pinned=True,
            message_count=27,
        ),
        make_session(
            "sess-old-notes",
            "舊筆記：2025 年的除錯紀錄",
            "整理去年的問題清單，順便把時間軸補齊。",
            "/Users/wai/Projects/portal",
            "main",
            "claude-sonnet-4-5",
            "anthropic",
            ago(days=40),
            message_count=11,
        ),
        make_session(
            "sess-archive",
            "研究 SwiftUI 動畫曲線",
            "spring 與 easeInOut 在列表展開時的差異。",
            "/Users/you/Projects/portal",
            "main",
            "claude-sonnet-4-5",
            "anthropic",
            ago(days=3),
            archived=True,
            message_count=14,
        ),
    ],
    "messages": {},
    "skills": [
        {"name": "code-review", "description": "審查差異並回報具體缺陷", "category": "開發", "enabled": True, "provenance": "bundled", "locked": False, "usage": 42},
        {"name": "docs-writer", "description": "把程式碼變更寫成使用者文件", "category": "寫作", "enabled": True, "provenance": "bundled", "locked": False, "usage": 17},
        {"name": "release-notes", "description": "從合併記錄產生版本說明", "category": "寫作", "enabled": False, "provenance": "hub", "locked": False, "usage": 3},
        {"name": "db-migration", "description": "產生可回滾的資料庫遷移", "category": "資料", "enabled": True, "provenance": "hub", "locked": False, "usage": 8},
        {"name": "incident-report", "description": "整理事故時間軸與後續處理", "category": "營運", "enabled": True, "provenance": "bundled", "locked": True, "usage": 5},
        {"name": "ui-audit", "description": "檢查介面的對比、可觸及範圍與一致性", "category": "設計", "enabled": False, "provenance": "local", "locked": False, "usage": 0},
    ],
    "toolsets": [
        {"name": "filesystem", "label": "檔案系統", "description": "讀寫工作目錄內的檔案", "configured": True, "enabled": True, "tools": ["read_file", "write_file", "list_dir", "search"]},
        {"name": "terminal", "label": "終端機", "description": "在沙箱內執行 shell 指令", "configured": True, "enabled": True, "tools": ["terminal", "execute_code"]},
        {"name": "browser", "label": "瀏覽器", "description": "開啟網頁、截圖、填表", "configured": True, "enabled": False, "tools": ["browser_navigate", "browser_click", "browser_snapshot"]},
        {"name": "web", "label": "網路搜尋", "description": "搜尋與擷取公開網頁", "configured": True, "enabled": True, "tools": ["web_search", "web_fetch"]},
        {"name": "memory", "label": "記憶", "description": "讀寫代理的長期記憶", "configured": True, "enabled": True, "tools": ["memory_search", "memory_write"]},
        {"name": "delegation", "label": "委派", "description": "把子任務交給其他代理", "configured": False, "enabled": False, "tools": ["delegate", "subagent_status"]},
    ],
    "mcp_servers": [
        {"name": "github", "transport": "http", "url": "https://mcp.example.com/github", "enabled": True, "tools": ["create_issue", "list_prs", "comment"]},
        {"name": "postgres", "transport": "stdio", "command": "npx", "args": ["-y", "@modelcontextprotocol/server-postgres"], "enabled": True, "tools": ["query", "describe_table"]},
        {"name": "figma", "transport": "http", "url": "https://mcp.example.com/figma", "enabled": False, "tools": ["get_frame", "list_files"]},
    ],
    "profiles": [
        {"name": "default", "path": "/Users/you/.hermes", "display_name": "預設代理", "bot_title": "Hermes", "has_env": True, "is_default": True, "model": "claude-sonnet-4-5", "provider": "anthropic", "skill_count": 6},
        {"name": "research", "path": "/Users/you/.hermes/profiles/research", "display_name": "研究代理", "bot_title": "Research", "has_env": True, "is_default": False, "model": "gpt-5", "provider": "openai", "skill_count": 3},
        {"name": "ops", "path": "/Users/you/.hermes/profiles/ops", "display_name": "營運代理", "bot_title": "Ops", "has_env": False, "is_default": False, "model": "claude-sonnet-4-5", "provider": "anthropic", "skill_count": 2},
    ],
    "souls": {
        "default": "# Hermes\n\n你是 Hermes，一個直接、具體、會先動手再回報的代理。\n\n- 先讀檔案再下結論\n- 回答用繁體中文\n",
        "research": "# Research\n\n專注在資料來源與交叉驗證。\n",
        "ops": "# Ops\n\n優先保護生產環境，變更前先確認回滾方式。\n",
    },
    "cron_jobs": [
        {
            "id": "job-digest",
            "name": "每日晨間摘要",
            "prompt": "整理昨天各專案的未提交變更，列出需要我處理的事項。",
            "schedule": {"kind": "cron", "expr": "0 8 * * *", "display": "每天 08:00"},
            "schedule_display": "每天 08:00",
            "enabled": True,
            "deliver": "origin",
            "model": "claude-sonnet-4-5",
            "provider": "anthropic",
            "skills": ["code-review"],
            "script": None,
            "no_agent": False,
            "profile": "default",
            "state": "scheduled",
            "repeat": {"times": None, "completed": 12},
            "catch_up": True,
            "context_from": [],
            "last_run_at": ago(hours=3),
            "last_status": "success",
            "last_error": None,
            "last_delivery_error": None,
            "last_run_silent": False,
            "failure_streak": 0,
            "next_run_at": ahead(hours=21),
            "latest_execution": {"id": "exec-7f31", "status": "completed", "delivery_outcome": "delivered", "error": None, "claimed_at": ago(hours=3, minutes=2)},
            "created_at": ago(days=30),
        },
        {
            "id": "job-backup",
            "name": "每週資料庫備份",
            "prompt": "執行備份腳本並回報結果。",
            "schedule": {"kind": "cron", "expr": "0 3 * * 1", "display": "每週一 03:00"},
            "schedule_display": "每週一 03:00",
            "enabled": True,
            "deliver": "local",
            "model": None,
            "provider": None,
            "skills": [],
            "script": "/Users/you/Projects/ops/backup.sh",
            "no_agent": True,
            "profile": "default",
            "state": "scheduled",
            "repeat": {"times": None, "completed": 4},
            "catch_up": False,
            "context_from": [],
            "last_run_at": ago(days=2),
            "last_status": "failed",
            "last_error": "備份腳本以狀態 2 結束：磁碟空間不足",
            "last_delivery_error": None,
            "last_run_silent": False,
            "failure_streak": 2,
            "next_run_at": ahead(days=3),
            "latest_execution": {"id": "exec-22a0", "status": "failed", "delivery_outcome": None, "error": "磁碟空間不足", "claimed_at": ago(days=2, minutes=1)},
            "created_at": ago(days=60),
        },
        {
            "id": "job-release",
            "name": "版本說明草稿",
            "prompt": "根據本週的合併記錄產生版本說明草稿。",
            "schedule": {"kind": "interval", "minutes": 10080, "display": "每 7 天"},
            "schedule_display": "每 7 天",
            "enabled": False,
            "deliver": "telegram",
            "model": "claude-sonnet-4-5",
            "provider": "anthropic",
            "skills": ["release-notes"],
            "script": None,
            "no_agent": False,
            "profile": "default",
            "state": "paused",
            "repeat": {"times": 8, "completed": 3},
            "catch_up": False,
            "context_from": ["job-digest"],
            "last_run_at": ago(days=9),
            "last_status": "success",
            "last_error": None,
            "last_delivery_error": "Telegram 目標未設定",
            "last_run_silent": False,
            "failure_streak": 0,
            "next_run_at": None,
            "latest_execution": None,
            "created_at": ago(days=45),
        },
        {
            "id": "job-once",
            "name": "一次性遷移檢查",
            "prompt": "檢查資料庫遷移腳本是否可回滾。",
            "schedule": {"kind": "once", "run_at": ahead(hours=5), "display": "一次：今天 19:00"},
            "schedule_display": "一次：今天 19:00",
            "enabled": True,
            "deliver": "origin",
            "model": "claude-sonnet-4-5",
            "provider": "anthropic",
            "skills": ["db-migration"],
            "script": None,
            "no_agent": False,
            "profile": "default",
            "state": "scheduled",
            "repeat": {"times": 1, "completed": 0},
            "catch_up": False,
            "context_from": [],
            "last_run_at": None,
            "last_status": None,
            "last_error": None,
            "last_delivery_error": None,
            "last_run_silent": False,
            "failure_streak": 0,
            "next_run_at": ahead(hours=5),
            "latest_execution": None,
            "created_at": ago(days=1),
        },
    ],
    "platforms": [
        {
            "id": "telegram",
            "name": "Telegram",
            "description": "在 Telegram 群組或私訊中與代理對話",
            "docs_url": "https://core.telegram.org/bots",
            "configured": True,
            "enabled": True,
            "gateway_running": True,
            "state": "connected",
            "error_code": None,
            "error_message": None,
            "env_vars": [
                {"key": "TELEGRAM_BOT_TOKEN", "description": "BotFather 發出的權杖", "is_set": True, "required": True},
                {"key": "TELEGRAM_HOME_CHANNEL", "description": "預設傳送目標", "is_set": True, "required": False},
            ],
            # The real gateway sends the platform's HomeChannel record
            # (gateway/config.py: `to_dict()`), never a bare chat id; a string
            # here hid a typeMismatch that broke the whole settings screen.
            "home_channel": {
                "platform": "telegram",
                "chat_id": "-1001234567890",
                "name": "Hermes 部署通知",
            },
            "ingress_url": None,
            "updated_at": ago(days=2),
            "relay_fronted": False,
            "relay_exclusive": False,
            "disabled_by_relay": False,
        },
        {
            "id": "discord",
            "name": "Discord",
            "description": "在 Discord 伺服器頻道中與代理對話",
            "docs_url": "https://discord.com/developers/docs",
            "configured": False,
            "enabled": False,
            "gateway_running": False,
            "state": "not_configured",
            "error_code": None,
            "error_message": None,
            "env_vars": [
                {"key": "DISCORD_BOT_TOKEN", "description": "Discord 開發者後台的權杖", "is_set": False, "required": True},
            ],
            "home_channel": None,
            "ingress_url": None,
            "updated_at": None,
            "relay_fronted": True,
            "relay_exclusive": False,
            "disabled_by_relay": False,
        },
        {
            "id": "whatsapp",
            "name": "WhatsApp",
            "description": "透過 WhatsApp 橋接服務接收與回覆訊息",
            "docs_url": None,
            "configured": True,
            "enabled": True,
            "gateway_running": False,
            "state": "error",
            "error_code": "bridge_unreachable",
            "error_message": "橋接服務沒有回應（連線逾時）",
            "env_vars": [
                {"key": "WHATSAPP_BRIDGE_URL", "description": "橋接服務位址", "is_set": True, "required": True},
            ],
            "home_channel": None,
            "ingress_url": None,
            "updated_at": ago(hours=6),
            "relay_fronted": False,
            "relay_exclusive": False,
            "disabled_by_relay": False,
        },
    ],
    "webhooks": {
        "enabled": True,
        "base_url": "https://hooks.example.com/hermes",
        "subscriptions": [
            {"name": "github-push", "id": "wh-1", "enabled": True, "path": "/github", "platform": "github", "details": "GitHub push 事件", "events": ["push", "pull_request"], "skills": ["code-review"], "deliver": "origin", "deliver_only": False, "prompt": "檢查這次推送改了什麼，並回報風險。", "signature": "sha256", "url": "https://hooks.example.com/hermes/github", "secret_set": True},
            {"name": "stripe-invoice", "id": "wh-2", "enabled": False, "path": "/stripe", "platform": "stripe", "details": "Stripe 發票通知", "events": ["invoice.paid"], "skills": [], "deliver": "telegram", "deliver_only": True, "prompt": "把發票摘要送到 Telegram。", "signature": None, "url": "https://hooks.example.com/hermes/stripe", "secret_set": False},
        ],
    },
    "config": {
        "agent": {"reasoning_effort": "medium", "personalities": ["direct", "concise"], "service_tier": "standard"},
        "display": {
            "show_reasoning": True,
            "platforms": ["desktop", "ios"],
            "personality": "direct",
            "skin": "portal",
            "interim_assistant_messages": True,
            "busy_input_mode": "queue",
            "timestamps": True,
            "tool_progress": True,
        },
        "desktop": {"font_family": "Mona Sans", "repo_scan_enabled": True, "repo_scan_roots": ["/Users/you/Projects"], "repo_scan_exclude_paths": ["node_modules"]},
        "terminal": {"cwd": "/Users/you/Documents/hermes_ios", "font_family": "JetBrains Mono"},
        "voice": {
            "max_recording_seconds": 120,
            "auto_tts": False,
            "stop_phrases": ["停止", "好了"],
            "thinking_sound": True,
            "barge_in": True,
            "barge_in_threshold_multiplier": 1.5,
            "silence_duration": 1.2,
        },
        "stt": {"provider": "whisper", "model": "large-v3"},
    },
    "env": {
        "ANTHROPIC_API_KEY": {"description": "Anthropic API 金鑰", "category": "providers", "is_set": True, "is_password": True, "redacted_value": "sk-ant-…9f2a", "advanced": False, "tools": [], "provider": "anthropic", "provider_label": "Anthropic"},
        "OPENAI_API_KEY": {"description": "OpenAI API 金鑰", "category": "providers", "is_set": True, "is_password": True, "redacted_value": "sk-…7c1d", "advanced": False, "tools": [], "provider": "openai", "provider_label": "OpenAI"},
        "FIRECRAWL_API_KEY": {"description": "Firecrawl 擷取服務金鑰", "category": "tools", "is_set": False, "is_password": True, "redacted_value": None, "advanced": False, "tools": ["web_fetch"], "provider": "firecrawl", "provider_label": "Firecrawl"},
        "TELEGRAM_BOT_TOKEN": {"description": "Telegram BotFather 權杖", "category": "messaging", "is_set": True, "is_password": True, "redacted_value": "1234:…abcd", "advanced": False, "tools": [], "provider": "telegram", "provider_label": "Telegram"},
        "TERMINAL_TIMEOUT": {"description": "終端指令逾時秒數", "category": "advanced", "is_set": True, "is_password": False, "redacted_value": "1800", "advanced": True, "tools": ["terminal"], "provider": None, "provider_label": None},
    },
    "memory": {"active": "builtin", "builtin_files": {"memory": 128, "user": 14}},
    "curator": {"enabled": True, "paused": False, "interval_hours": 24, "last_run_at": ago(hours=7), "min_idle_hours": 2, "stale_after_days": 30, "archive_after_days": 90},
    "review_files": {
        "uncommitted": [
            {"path": "HermesIOS/Core/Models/HermesModels.swift", "added": 96, "removed": 18, "status": "M", "staged": False},
            {"path": "HermesIOS/Features/Tabs/TabViews.swift", "added": 41, "removed": 6, "status": "M", "staged": True},
            {"path": "HermesIOS/Features/Capabilities/SkillsListView.swift", "added": 182, "removed": 0, "status": "A", "staged": False},
            {"path": "docs/ios-port-contract.md", "added": 4, "removed": 2, "status": "M", "staged": False},
            {"path": "scripts/mock-gateway.py", "added": 0, "removed": 0, "status": "?", "staged": False},
        ],
        "branch": [
            {"path": "HermesIOS/Core/Networking/HermesClient.swift", "added": 22, "removed": 9, "status": "M", "staged": False},
            {"path": "HermesIOS/Core/State/HermesStore.swift", "added": 15, "removed": 3, "status": "M", "staged": False},
        ],
        "last_turn": [
            {"path": "HermesIOS/Core/Models/HermesModels.swift", "added": 96, "removed": 18, "status": "M", "staged": False},
        ],
    },
    "tree": {
        "/Users/you/Documents/hermes_ios": [
            {"name": "HermesIOS", "path": "/Users/you/Documents/hermes_ios/HermesIOS", "is_directory": True},
            {"name": "HermesIOS.xcodeproj", "path": "/Users/you/Documents/hermes_ios/HermesIOS.xcodeproj", "is_directory": True},
            {"name": "docs", "path": "/Users/you/Documents/hermes_ios/docs", "is_directory": True},
            {"name": "scripts", "path": "/Users/you/Documents/hermes_ios/scripts", "is_directory": True},
            {"name": "README.md", "path": "/Users/you/Documents/hermes_ios/README.md", "is_directory": False},
            {"name": "report.pdf", "path": "/Users/you/Documents/hermes_ios/report.pdf", "is_directory": False},
        ],
        "/Users/you/Documents/hermes_ios/HermesIOS": [
            {"name": "App", "path": "/Users/you/Documents/hermes_ios/HermesIOS/App", "is_directory": True},
            {"name": "Core", "path": "/Users/you/Documents/hermes_ios/HermesIOS/Core", "is_directory": True},
            {"name": "DesignSystem", "path": "/Users/you/Documents/hermes_ios/HermesIOS/DesignSystem", "is_directory": True},
            {"name": "Features", "path": "/Users/you/Documents/hermes_ios/HermesIOS/Features", "is_directory": True},
            {"name": "Resources", "path": "/Users/you/Documents/hermes_ios/HermesIOS/Resources", "is_directory": True},
        ],
        "/Users/you/Documents/hermes_ios/HermesIOS/Core": [
            {"name": "Models", "path": "/Users/you/Documents/hermes_ios/HermesIOS/Core/Models", "is_directory": True},
            {"name": "Networking", "path": "/Users/you/Documents/hermes_ios/HermesIOS/Core/Networking", "is_directory": True},
            {"name": "State", "path": "/Users/you/Documents/hermes_ios/HermesIOS/Core/State", "is_directory": True},
            {"name": "Storage", "path": "/Users/you/Documents/hermes_ios/HermesIOS/Core/Storage", "is_directory": True},
        ],
        "/Users/you/Documents/hermes_ios/HermesIOS/Core/Models": [
            {"name": "HermesChat.swift", "path": "/Users/you/Documents/hermes_ios/HermesIOS/Core/Models/HermesChat.swift", "is_directory": False},
            {"name": "HermesModels.swift", "path": "/Users/you/Documents/hermes_ios/HermesIOS/Core/Models/HermesModels.swift", "is_directory": False},
        ],
    },
    "files": {
        "/Users/you/Documents/hermes_ios/HermesIOS/Core/Models/HermesModels.swift": (
            "import Foundation\n\n"
            "/// One scheduled job.\n"
            "struct CronJob: Codable, Identifiable, Hashable {\n"
            "    var id: String\n"
            "    var schedule: String?\n"
            "    var deliver: String?\n"
            "}\n"
        ),
        "/Users/you/Documents/hermes_ios/README.md": (
            "# Hermes iOS\n\n"
            "把 Hermes desktop 的設計與功能移植到 iPhone 與 iPad。\n\n"
            "## 結構\n\n"
            "- `HermesIOS/App` — 入口與分頁外殼\n"
            "- `HermesIOS/Core` — 網路、狀態、模型\n"
            "- `HermesIOS/DesignSystem` — 配色、字體、元件\n"
            "- `HermesIOS/Features` — 各功能畫面\n"
        ),
    },
}


def transcript_for(sid):
    """A transcript in the shape the gateway's REST transcript really serves:
    `content` (never `text`), tool calls in the OpenAI shape with their
    arguments as a JSON string, and a tool row whose content is the tool's own
    JSON result string."""
    return [
        {
            "id": 1,
            "role": "user",
            "content": "幫我看一下例程列表為什麼是空的。",
            "timestamp": ago(minutes=40),
        },
        {
            "id": 2,
            "role": "assistant",
            "content": "我先讀一下 `/api/cron/jobs` 的回應形狀，再比對 `CronJob` 的解碼。",
            "reasoning": "使用者說例程列表是空的。先確認是網路錯誤還是解碼錯誤：讀後端 router 的回應，再看 Swift 模型的欄位型別。",
            "tool_calls": [
                {"id": "call-1", "call_id": "call-1", "type": "function",
                 "function": {"name": "read_file",
                              "arguments": json.dumps({"path": "hermes_cli/web_routers/cron.py"}, ensure_ascii=False)}},
                {"id": "call-2", "call_id": "call-2", "type": "function",
                 "function": {"name": "terminal",
                              "arguments": json.dumps({"command": "curl -s localhost:49272/api/cron/jobs | head -c 200"},
                                                      ensure_ascii=False)}},
            ],
            "timestamp": ago(minutes=39),
        },
        {
            "id": 3,
            "role": "tool",
            "tool_call_id": "call-2",
            "tool_name": "terminal",
            "content": json.dumps({"output": '{"detail":"Unauthorized"}', "exit_code": 1, "error": None},
                                  ensure_ascii=False),
            "timestamp": ago(minutes=39),
        },
        # A tool row whose call is not in the transcript: it still has to read
        # as a tool call, not as JSON.
        {
            "id": 4,
            "role": "tool",
            "tool_call_id": "call-9",
            "tool_name": "read_file",
            "content": json.dumps({"path": "docs/notes.md", "content": "# 筆記\n待辦：補上測試"},
                                  ensure_ascii=False),
            "timestamp": ago(minutes=39),
        },
        {
            "id": 5,
            "role": "assistant",
            "content": (
                "找到原因了。閘道器的 `deliver` 是字串、`schedule` 是物件，"
                "而 `CronJob` 把它們宣告成 `Bool?` 與 `String?`，所以每一筆都在解碼時失敗。\n\n"
                "```swift\n"
                "struct CronJob: Codable {\n"
                "    var deliver: String?\n"
                "    var schedule: String?\n"
                "}\n"
                "```\n\n"
                "我改成用寬鬆字典解讀，兩種形狀都吃得到。"
            ),
            "timestamp": ago(minutes=38),
        },
        {
            "id": 6,
            "role": "user",
            "content": "好，那設定分頁的 13 個畫面也一起補上。",
            "timestamp": ago(minutes=20),
        },
        {
            "id": 7,
            "role": "assistant",
            "content": "已經分派給設定 worker，目前在讀 `docs/inventory/settings.md`。完成後我會回報建置結果。",
            "timestamp": ago(minutes=19),
        },
        # A Markdown table, the way a reply that reports a scan delivers one.
        {
            "id": 8,
            "role": "assistant",
            "content": "| 輸出編號 | 嚴重度 | 阻斷/高/中/低 |\n| --- | --- | --- |\n| 1 | 高 | 是 |\n| 2 | 中 | 否 |",
            "timestamp": ago(minutes=18),
        },
        # A background process the gateway reports: it is not prose, and the
        # desktop draws it as its own expandable line.
        {
            "id": 9,
            "role": "assistant",
            "display_kind": "process_complete",
            "display_metadata": {"display_text": "Background Process Failed (exit 1): bash /home/ubuntu/.hermes/cache/scratch/jetson-autorestore.sh"},
            "content": "[IMPORTANT: Background process proc_b3bff4b3cef9 exited (exit code 1).\nCommand: bash /home/ubuntu/.hermes/cache/scratch/jetson-autorestore.sh\nOutput:\n\n===> Starting restore\nline two of output\n\nline after a blank line\nstill part of the same process]",
            "timestamp": ago(minutes=17),
        },
        # A long reply, so the conversation is taller than the screen and the
        # transcript can actually be scrolled.
        {
            "id": 10,
            "role": "assistant",
            "content": "\n".join(
                f"第 {index} 點：把這一段的說明寫清楚，測試才能讀得到中間的內容。"
                for index in range(1, 15)
            ),
            "timestamp": ago(minutes=16),
        },
    ]


#: The file the mock's reply delivers with a `MEDIA:` tag.
REPORT_PDF = "/Users/you/Documents/hermes_ios/report.pdf"


def make_pdf(text="Hermes report"):
    """A one-page PDF, built with a correct cross-reference table."""
    stream = f"BT /F1 18 Tf 20 100 Td ({text}) Tj ET".encode()
    objects = [
        b"<</Type/Catalog/Pages 2 0 R>>",
        b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
        b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 300 200]/Contents 4 0 R/Resources<</Font<</F1 5 0 R>>>>>>",
        b"<</Length " + str(len(stream)).encode() + b">>stream\n" + stream + b"\nendstream",
        b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>",
    ]
    out = bytearray(b"%PDF-1.4\n")
    offsets = []
    for number, body in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{number} 0 obj".encode() + body + b"endobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n".encode()
    for offset in offsets:
        out += f"{offset:010d} 00000 n \n".encode()
    out += f"trailer<</Size {len(objects) + 1}/Root 1 0 R>>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


BINARIES = {REPORT_PDF: make_pdf()}


def seed_messages():
    for row in STATE["sessions"]:
        STATE["messages"][row["id"]] = transcript_for(row["id"])


seed_messages()

# --------------------------------------------------------------------------- auth

import base64
import hashlib

PENDING = {}   # broker -> {challenge, redirect, state}
ISSUED = {}    # code -> {challenge, redirect, state}
TOKENS = set() # live access tokens
# A deployment session token, the way `HERMES_DASHBOARD_SESSION_TOKEN` works on
# a real gateway: it is accepted on its own and never expires.
DEPLOYMENT_TOKEN = os.environ.get("MOCK_DEPLOYMENT_TOKEN", "")
# A signed-in access token a test hands the app, so the app starts with a
# session instead of the sign-in screen (which no test can complete: the
# native flow ends in a system auth sheet).
SIGNED_IN_TOKEN = os.environ.get("MOCK_SIGNED_IN_TOKEN", "")
# Refuse the capability calls while accepting everything else, so the app
# reaches the capability screens and shows the load error there — the state
# `assertNoLoadError` exists to catch.
MOCK_DENY_CAPABILITIES = os.environ.get("MOCK_DENY_CAPABILITIES") == "1"
TICKETS = set()


def s256(verifier: str) -> str:
    digest = hashlib.sha256(verifier.encode()).digest()
    return base64.urlsafe_b64encode(digest).rstrip(b"=").decode()


CURRENT_HANDLER = None


def bearer_ok(handler) -> bool:
    if not AUTH_ON:
        return True
    if handler is None:
        return False
    # The real gate reads a bearer first and falls back to the session-token
    # header only when no bearer was sent, so the mock accepts either — and
    # never both at once, exactly like the gateway.
    header = handler.headers.get("Authorization") or ""
    if header.startswith("Bearer "):
        token = header[7:].strip()
        return token in TOKENS or (bool(SIGNED_IN_TOKEN) and token == SIGNED_IN_TOKEN)
    token = handler.headers.get("X-Hermes-Session-Token") or ""
    if not token:
        return False
    return token in TOKENS or (bool(DEPLOYMENT_TOKEN) and token == DEPLOYMENT_TOKEN)


#: Paths whose bearer refusal has already been spent, per path.
FLAGGED_BEARER_OK: dict = {}


#: The commands the mock offers, in the shape `complete.slash` answers.
SLASH_COMMANDS = [
    ("/goal", "設定持續目標，讓 Hermes 跨回合工作直到完成", "command"),
    ("/subgoal", "為目前目標新增或管理額外條件", "command"),
    ("/clear", "清空這個對話的畫面", "command"),
    ("/compact", "壓縮目前的對話脈絡，只留重點", "command"),
    ("/model", "切換這個對話使用的模型", "command"),
    ("/personality", "切換助理的人格", "command"),
    ("/status", "查看連線與工作階段狀態", "command"),
    ("/memory", "查看或編輯長期記憶", "command"),
    ("/code-review", "逐檔檢查程式碼變更並指出問題", "skill"),
    ("/debug", "追查錯誤的根本原因", "skill"),
]


def slash_items(text: str) -> list:
    """The completions for what the user has typed so far."""
    query = text.lstrip("/").strip().lower()
    items = []
    for name, description, kind in SLASH_COMMANDS:
        if query and not name.lstrip("/").lower().startswith(query):
            continue
        items.append({"text": name, "display": name, "meta": description, "kind": kind})
    return items


def gate_refusal(presented: bool) -> dict:
    """The gated middleware's 401 envelope, verbatim.

    A real gateway answers scoped calls with ``{"error", "detail", "reason",
    "login_url"}`` and only ``session_expired`` / ``unauthenticated`` mean the
    session is gone; any other 401 is a per-endpoint permission answer. The app
    keys on exactly that, so the mock must not send a bare ``{"detail": ...}``.
    """
    if presented:
        return {
            "error": "session_expired",
            "detail": "Unauthorized",
            "reason": "invalid_or_expired_session",
            "login_url": "/login",
        }
    return {
        "error": "unauthenticated",
        "detail": "Unauthorized",
        "reason": "no_session",
        "login_url": "/login",
    }


def r_native_authorize(m, q, body):
    challenge = q.get("code_challenge", [""])[0]
    method = q.get("code_challenge_method", [""])[0]
    redirect = q.get("redirect_uri", [""])[0]
    state = q.get("state", [""])[0]
    if method.upper() != "S256" or not challenge:
        return 400, {"detail": "PKCE S256 challenge required"}
    if not redirect.startswith("http://127.0.0.1:"):
        return 400, {"detail": "redirect_uri must be a loopback URL"}
    broker = uuid.uuid4().hex
    PENDING[broker] = {"challenge": challenge, "redirect": redirect, "state": state}
    return 302, {"Location": f"/login?broker={broker}"}


def r_login_page(m, q, body):
    broker = q.get("broker", [""])[0]
    html = (
        "<!doctype html><html><meta name='viewport' content='width=device-width,initial-scale=1'>"
        "<body style='font:16px -apple-system;padding:40px 24px'>"
        "<h2>Hermes 登入</h2>"
        f"<form method='post' action='/auth/login?broker={broker}'>"
        "<p><input name='username' placeholder='帳號' style='width:100%;padding:12px;font-size:16px'></p>"
        "<p><input name='password' type='password' placeholder='密碼' style='width:100%;padding:12px;font-size:16px'></p>"
        "<p><button style='width:100%;padding:14px;font-size:16px'>登入</button></p>"
        "</form></body></html>"
    )
    return 200, html.encode("utf-8")


def r_password_login(m, q, body):
    broker = q.get("broker", [""])[0]
    pending = PENDING.pop(broker, None)
    if pending is None:
        return 400, {"detail": "unknown or expired sign-in"}
    code = uuid.uuid4().hex
    ISSUED[code] = pending
    sep = "&" if "?" in pending["redirect"] else "?"
    return 302, {"Location": f"{pending['redirect']}{sep}code={code}&state={pending['state']}"}


def r_native_token(m, q, body):
    body = body or {}
    code = body.get("code") or ""
    verifier = body.get("code_verifier") or ""
    issued = ISSUED.pop(code, None)
    if issued is None or s256(verifier) != issued["challenge"]:
        return 400, {"detail": "Invalid or expired authorization code."}
    access = uuid.uuid4().hex
    TOKENS.add(access)
    return 200, {
        "access_token": access,
        "refresh_token": "rt-" + uuid.uuid4().hex,
        "token_type": "Bearer",
        "expires_at": time.time() + 3600,
        "provider": "basic",
        "user_id": "u-demo",
    }


def r_native_refresh(m, q, body):
    body = body or {}
    if not body.get("refresh_token"):
        return 400, {"detail": "refresh_token required"}
    if DEAD_REFRESH:
        return 401, {"error": "session_expired",
                     "detail": "Refresh token expired or invalid; start a new sign-in."}
    access = uuid.uuid4().hex
    TOKENS.add(access)
    return 200, {
        "access_token": access,
        "refresh_token": "rt-" + uuid.uuid4().hex,
        "token_type": "Bearer",
        "expires_at": time.time() + 3600,
        "provider": "basic",
        "user_id": "u-demo",
    }


def r_ws_ticket(m, q, body):
    if not bearer_ok(CURRENT_HANDLER):
        return 401, gate_refusal(bool(CURRENT_HANDLER and CURRENT_HANDLER.headers.get("Authorization")))
    ticket = uuid.uuid4().hex
    TICKETS.add(ticket)
    return 200, {"ticket": ticket, "ttl_seconds": 30}


# --------------------------------------------------------------------------- helpers


def find_session(sid):
    for row in STATE["sessions"]:
        if row["id"] == sid:
            return row
    return None


def parse_model_switch_value(value):
    """The `config.set` model value: `<model> [--provider p] [--session|--once|--global] ...`.
    Only the model and provider matter to the mock; the flags ride along."""
    parts = (value or "").split()
    model = parts[0] if parts else ""
    provider = ""
    for index, part in enumerate(parts):
        if part == "--provider" and index + 1 < len(parts):
            provider = parts[index + 1]
    return model, provider


def ok(**extra):
    payload = {"ok": True}
    payload.update(extra)
    return 200, payload


def review_scope(scope):
    return STATE["review_files"].get(scope or "uncommitted", [])


def diff_for(path):
    return (
        f"--- a/{path}\n"
        f"+++ b/{path}\n"
        "@@ -351,7 +351,7 @@ struct CronJob: Codable, Identifiable, Hashable {\n"
        "-    var deliver: Bool?\n"
        "+    var deliver: String?\n"
        "     var schedule: String?\n"
        "+    var scheduleKind: String?\n"
        "     var enabled: Bool?\n"
    )


# --------------------------------------------------------------------------- late additions

PLUGINS = [
    {"name": "kanban", "key": "kanban", "version": "1.4.2", "description": "把對話變成看板卡片", "source": "bundled", "status": "enabled", "portable": False, "has_desktop_half": True, "catalog_name": "kanban", "catalog_tier": "official", "update_available": False, "tools": ["kanban.run"]},
    {"name": "radio", "key": "radio", "version": "0.9.1", "description": "狀態列的電台播放", "source": "bundled", "status": "disabled", "portable": False, "has_desktop_half": False, "catalog_name": "radio", "catalog_tier": "official", "update_available": True, "update_target": "1.0.0", "tools": []},
    {"name": "hello-runtime", "key": "hello-runtime", "version": "2.0.0", "description": "在設定裡示範外掛設定頁", "source": "hub", "status": "enabled", "portable": True, "has_desktop_half": True, "catalog_name": "hello-runtime", "catalog_tier": "community", "update_available": False, "tools": []},
]

CONNECTOR_CATALOG = [
    {"slug": "github", "name": "GitHub", "description": "議題、PR 與程式碼", "category": "開發"},
    {"slug": "slack", "name": "Slack", "description": "頻道訊息與通知", "category": "通訊"},
    {"slug": "notion", "name": "Notion", "description": "頁面與資料庫", "category": "文件"},
    {"slug": "gmail", "name": "Gmail", "description": "讀取與寄送郵件", "category": "郵件"},
]

CONNECTOR_LIST = [
    {"connector": "github", "enabled": True, "connected": True, "connection_status": "connected", "status_reason": None, "gateway_disabled_tools": []},
    {"connector": "notion", "enabled": True, "connected": False, "connection_status": "expired", "status_reason": "存取權杖已過期", "gateway_disabled_tools": ["create_page"]},
    {"connector": "slack", "enabled": False, "connected": False, "connection_status": "off", "status_reason": None, "gateway_disabled_tools": []},
]

CONNECTOR_ACCOUNTS = [
    {"connection_id": "conn-1", "connector": "github", "status": "connected", "label": "wai@example.com", "alias": "個人", "active": True, "disabled": False, "created_at": ago(days=20)},
    {"connection_id": "conn-2", "connector": "notion", "status": "expired", "status_reason": "需要重新驗證", "label": "wai@example.com", "active": True, "disabled": False, "created_at": ago(days=40)},
]

CONNECTOR_TOOLS = {
    "github": [
        {"slug": "create_issue", "name": "建立議題", "description": "在儲存庫建立一個議題", "facet": "issues", "categories": ["write"], "no_auth": False, "deprecated": False},
        {"slug": "list_prs", "name": "列出 PR", "description": "列出開啟中的 pull request", "facet": "pulls", "categories": ["read"], "no_auth": False, "deprecated": False},
        {"slug": "merge_pr", "name": "合併 PR", "description": "合併一個 pull request", "facet": "pulls", "categories": ["write"], "no_auth": False, "deprecated": False},
    ],
    "notion": [
        {"slug": "search", "name": "搜尋", "description": "搜尋頁面與資料庫", "facet": "search", "categories": ["read"], "no_auth": False, "deprecated": False},
        {"slug": "create_page", "name": "建立頁面", "description": "新增一個頁面", "facet": "pages", "categories": ["write"], "no_auth": False, "deprecated": False},
    ],
    "slack": [
        {"slug": "post_message", "name": "發送訊息", "description": "在頻道發送一則訊息", "facet": "chat", "categories": ["write"], "no_auth": False, "deprecated": False},
        {"slug": "list_channels", "name": "列出頻道", "description": "列出工作區的頻道", "facet": "channels", "categories": ["read"], "no_auth": False, "deprecated": False},
    ],
}


def r_usage(m, q, body):
    days = int(q.get("days", ["30"])[0])
    return 200, {
        "period_days": days,
        "totals": {
            "input_tokens": 4_812_300,
            "output_tokens": 391_240,
            "reasoning_tokens": 88_120,
            "cache_read_tokens": 3_120_000,
            "api_calls": 1_284,
            "sessions": 96,
            "actual_cost": 31.42,
            "estimated_cost": 31.9,
        },
        "by_model": [
            {"model": "claude-sonnet-4-5", "provider": "anthropic", "input_tokens": 3_920_000, "output_tokens": 310_000, "api_calls": 1_012, "sessions": 74, "cost": 24.8},
            {"model": "gpt-5", "provider": "openai", "input_tokens": 612_300, "output_tokens": 58_240, "api_calls": 198, "sessions": 15, "cost": 5.1},
            {"model": "claude-haiku-4-5", "provider": "anthropic", "input_tokens": 280_000, "output_tokens": 23_000, "api_calls": 74, "sessions": 7, "cost": 1.52},
        ],
        "daily": [
            {"day": (NOW - timedelta(days=offset)).strftime("%Y-%m-%d"), "input_tokens": 120_000 + offset * 3_000, "output_tokens": 9_000 + offset * 400, "api_calls": 32 + offset, "cost": round(0.9 + offset * 0.05, 2)}
            for offset in range(6, -1, -1)
        ],
        "tools": [
            {"tool": "read_file", "count": 812, "percentage": 0.41},
            {"tool": "terminal", "count": 431, "percentage": 0.22},
            {"tool": "write_file", "count": 298, "percentage": 0.15},
            {"tool": "web_search", "count": 187, "percentage": 0.09},
            {"tool": "memory_search", "count": 96, "percentage": 0.05},
        ],
    }


def r_config_defaults(m, q, body):
    return 200, {
        "agent.reasoning_effort": "medium",
        "display.show_reasoning": True,
        "voice.max_recording_seconds": 120,
        "terminal.cwd": "",
    }


def r_cron_blueprints(m, q, body):
    return 200, {"blueprints": [
        {
            "key": "morning-digest",
            "title": "晨間摘要",
            "details": "每天早上整理各專案的未提交變更與待辦。",
            "category": "生產力",
            "tags": ["摘要", "每日"],
            "fields": [
                {"name": "schedule", "kind": "text", "label": "排程", "default_value": "0 8 * * *", "options": [], "optional": False, "strict": False, "help": "cron 或自然語言，例如「每天 8 點」"},
                {"name": "deliver", "kind": "enum", "label": "傳送到", "default_value": "origin", "options": ["origin", "local", "telegram"], "optional": False, "strict": True, "help": "結果要送到哪裡"},
            ],
            "prefill": {"name": "晨間摘要", "prompt": "整理昨天各專案的未提交變更，列出需要我處理的事項。", "schedule": "0 8 * * *", "deliver": "origin", "skills": ["code-review"]},
        },
        {
            "key": "release-notes",
            "title": "版本說明",
            "details": "從合併記錄產生版本說明草稿。",
            "category": "開發",
            "tags": ["文件", "每週"],
            "fields": [
                {"name": "schedule", "kind": "text", "label": "排程", "default_value": "0 9 * * 1", "options": [], "optional": False, "strict": False, "help": "cron 或自然語言"},
                {"name": "deliver", "kind": "enum", "label": "傳送到", "default_value": "local", "options": ["origin", "local", "telegram"], "optional": False, "strict": True, "help": "結果要送到哪裡"},
            ],
            "prefill": {"name": "版本說明", "prompt": "根據本週的合併記錄產生版本說明草稿。", "schedule": "0 9 * * 1", "deliver": "local", "skills": ["release-notes"]},
        },
    ]}


def r_cron_blueprint_instantiate(m, q, body):
    body = body or {}
    values = body.get("values") or {}
    return r_cron_create(m, q, {
        "name": values.get("name") or body.get("key") or "新例程",
        "prompt": values.get("prompt") or "（由範本建立）",
        "schedule": values.get("schedule") or "0 9 * * *",
        "deliver": values.get("deliver") or "origin",
        "skills": values.get("skills") or [],
    })


def r_cron_delivery_targets(m, q, body):
    return 200, {"targets": [
        {"id": "origin", "name": "這個對話", "home_env_var": None, "home_target_set": True},
        {"id": "local", "name": "僅儲存在本機", "home_env_var": None, "home_target_set": True},
        {"id": "telegram", "name": "Telegram", "home_env_var": "TELEGRAM_HOME_CHANNEL", "home_target_set": True},
        {"id": "discord", "name": "Discord", "home_env_var": "DISCORD_HOME_CHANNEL", "home_target_set": False},
    ]}


def r_curator_paused(m, q, body):
    paused = bool((body or {}).get("paused"))
    STATE["curator"]["paused"] = paused
    return ok(paused=paused)


def r_curator_run(m, q, body):
    return 200, {"name": "curator", "ok": True, "pid": 4310, "already_running": False}


def r_delegation_backend(m, q, body):
    return ok(backend=(body or {}).get("backend") or "builtin")


def r_delegation_ok(m, q, body):
    return ok()


def r_desktop_plugins_root(m, q, body):
    return 200, {"root": "/Users/you/.hermes/desktop-plugins"}


def r_desktop_plugins_list(m, q, body):
    path = q.get("path", [""])[0]
    return 200, {"entries": [
        {"name": "kanban", "path": f"{path}/kanban", "is_directory": True},
        {"name": "hello-runtime", "path": f"{path}/hello-runtime", "is_directory": True},
        {"name": "README.md", "path": f"{path}/README.md", "is_directory": False},
    ]}


def r_env_reveal(m, q, body):
    key = (body or {}).get("key")
    row = STATE["env"].get(key)
    if not row:
        return 404, {"detail": "Unknown env var"}
    return 200, {"key": key, "value": "sk-live-" + (key or "").lower().replace("_", "-")}


def r_gateway_restart(m, q, body):
    return 200, {"name": "gateway-restart", "ok": True, "pid": 4311, "already_running": False}


def r_memory_provider(m, q, body):
    name = (body or {}).get("provider") or "builtin"
    STATE["memory"]["active"] = name
    return ok(active=name)


def r_memory_provider_config(m, q, body):
    name = unquote(m.group("name"))
    if name != "hindsight":
        return 404, {"detail": "這個記憶提供者沒有可設定的欄位"}
    return 200, {
        "name": name,
        "label": "Hindsight",
        "docs_url": "https://example.com/hindsight",
        "fields": [
            {"key": "api_key", "label": "API 金鑰", "kind": "secret", "description": "Hindsight 服務的金鑰", "is_set": False, "value": None, "group": "連線", "inline": False},
            {"key": "base_url", "label": "服務位址", "kind": "text", "description": "Hindsight 端點", "is_set": True, "value": "https://hindsight.example.com", "group": "連線", "inline": False},
            {"key": "mode", "label": "模式", "kind": "select", "description": "寫入策略", "is_set": True, "value": "balanced", "group": "行為", "inline": True,
             "options": [{"value": "fast", "label": "快速", "description": "只寫入明確的事實"}, {"value": "balanced", "label": "平衡", "description": "預設"}, {"value": "deep", "label": "深入", "description": "每則訊息都推論"}]},
        ],
    }


def r_memory_reset(m, q, body):
    target = (body or {}).get("target") or "all"
    return 200, {"ok": True, "deleted": [f"memories/{target}-1.json", f"memories/{target}-2.json"]}


def r_platform(m, q, body):
    pid = unquote(m.group("id"))
    for platform in STATE["platforms"]:
        if platform["id"] == pid:
            if body:
                for key in ("enabled", "home_channel"):
                    if key in body:
                        platform[key] = body[key]
                return ok(id=pid)
            return 200, platform
    return 404, {"detail": "Unknown platform"}


def r_platform_test(m, q, body):
    pid = unquote(m.group("id"))
    for platform in STATE["platforms"]:
        if platform["id"] == pid:
            if not platform.get("configured"):
                return 200, {"ok": False, "message": "尚未設定權杖", "state": "not_configured"}
            platform["state"] = "connected"
            platform["gateway_running"] = True
            platform["error_code"] = None
            platform["error_message"] = None
            return 200, {"ok": True, "message": "連線正常，已收到測試訊息", "state": "connected"}
    return 404, {"detail": "Unknown platform"}


def r_relay_links(m, q, body):
    return 200, {"platforms": [
        {"platform": "telegram", "bot_url": "https://t.me/hermes_demo_bot", "accounts": [
            {"platform_user_id": "1001", "display_name": "Wai", "handle": "@wai"},
            {"platform_user_id": "1002", "display_name": "Deploy Bot", "handle": "@deploy"},
        ]},
        {"platform": "discord", "bot_url": "https://discord.com/oauth2/authorize?client_id=demo", "accounts": []},
    ]}


def r_relay_link(m, q, body):
    platform = unquote(m.group("platform"))
    return 200, {"platform": platform, "code": "LINK-4821", "command": f"/link LINK-4821", "bot_url": f"https://t.me/hermes_demo_bot", "expires_at": ahead(minutes=15)}


#: The Telegram pairings this mock has started. The real service keeps them
#: in the backend process's memory, and so does the mock.
TELEGRAM_PAIRINGS: dict = {}


def r_telegram_onboarding_start(m, q, body):
    """The pairing service mints a bot on the reader's behalf.

    The pairing is remembered in the mock's own memory, the way the real
    service keeps it in the backend process's memory: the status call only
    answers for a pairing this mock started.
    """
    pairing_id = f"pair-{uuid.uuid4().hex[:8]}"
    # `expire=1` hands back a pairing that is already gone, the way an expired
    # or claimed one answers.
    expired = (q.get("expire") or ["0"])[0] == "1"
    TELEGRAM_PAIRINGS[pairing_id] = {"polls": 0, "expired": expired}
    return 200, {
        "pairing_id": pairing_id,
        "suggested_username": "hermes_ios_bot",
        "deep_link": f"https://t.me/hermes_ios_bot?start={pairing_id}",
        "qr_payload": f"https://t.me/hermes_ios_bot?start={pairing_id}",
        "expires_at": iso(NOW + timedelta(minutes=10)),
    }


def r_telegram_onboarding_status(m, q, body):
    pairing_id = m.group("pairing")
    record = TELEGRAM_PAIRINGS.get(pairing_id)
    if record is None:
        return 404, {"detail": "Telegram setup session not found"}
    record["polls"] = record.get("polls", 0) + 1
    # A pairing that was expired or claimed is gone for good: the service
    # answers 410 and the reader has to start a new one.
    if record.get("expired"):
        TELEGRAM_PAIRINGS.pop(pairing_id, None)
        return 410, {"detail": "Telegram setup is no longer available. Start a new setup."}
    # The bot shows up on the second poll, the way a reader who scanned the
    # QR confirms it.
    if record["polls"] < 2:
        return 200, {"status": "waiting", "expires_at": iso(NOW + timedelta(minutes=10))}
    return 200, {
        "status": "ready",
        "bot_username": "hermes_ios_bot",
        "owner_user_id": "100200300",
        "expires_at": iso(NOW + timedelta(minutes=10)),
    }


def r_telegram_onboarding_apply(m, q, body):
    pairing_id = m.group("pairing")
    body = body or {}
    allowed = body.get("allowed_user_ids") or []
    if not allowed:
        return 400, {"detail": "Add at least one allowed Telegram user ID."}
    return 200, {
        "ok": True,
        "platform": "telegram",
        "bot_username": "hermes_ios_bot",
        "needs_restart": False,
    }


def r_telegram_onboarding_cancel(m, q, body):
    TELEGRAM_PAIRINGS.pop(m.group("pairing"), None)
    return 200, {"ok": True}


def r_relay_link_state(m, q, body):
    return 200, {"state": "pending", "reason": None}


def r_relay_account_delete(m, q, body):
    return ok()


def r_pairing(m, q, body):
    return 200, {
        "pending": [
            {"platform": "telegram", "user_id": "2001", "user_name": "Alex", "request_id": "req-2001", "age_minutes": 12},
            {"platform": "discord", "user_id": "3001", "user_name": "Sam", "request_id": "req-3001", "age_minutes": 48},
        ],
        "approved": [
            {"platform": "telegram", "user_id": "1001", "user_name": "Wai", "request_id": None, "age_minutes": None},
        ],
    }


def r_pairing_ok(m, q, body):
    return ok()


def r_webhook_enable(m, q, body):
    STATE["webhooks"]["enabled"] = True
    return 200, {"ok": True, "enabled": True, "needs_restart": False, "platform": None, "restart_error": None}


def r_webhook_create(m, q, body):
    body = body or {}
    name = body.get("name") or f"webhook-{uuid.uuid4().hex[:6]}"
    route = {
        "name": name,
        "details": body.get("details") or body.get("description") or "",
        "events": body.get("events") or ["push"],
        "skills": body.get("skills") or [],
        "deliver": body.get("deliver") or "origin",
        "deliver_only": bool(body.get("deliver_only")),
        "prompt": body.get("prompt") or "",
        "signature": body.get("signature"),
        "url": f"{STATE['webhooks']['base_url']}/{name}",
        "enabled": True,
        "secret_set": True,
        "id": f"wh-{uuid.uuid4().hex[:6]}",
        "path": f"/{name}",
        "platform": body.get("platform") or "custom",
    }
    STATE["webhooks"]["subscriptions"].append(route)
    return 200, {"route": route, "secret": "whsec_" + uuid.uuid4().hex}


def r_webhook_delete(m, q, body):
    name = unquote(m.group("name"))
    rows = STATE["webhooks"]["subscriptions"]
    STATE["webhooks"]["subscriptions"] = [r for r in rows if r.get("name") != name]
    return ok()


def r_webhook_enabled(m, q, body):
    name = unquote(m.group("name"))
    for route in STATE["webhooks"]["subscriptions"]:
        if route.get("name") == name:
            route["enabled"] = bool((body or {}).get("enabled"))
            return ok(name=name, enabled=route["enabled"])
    return 404, {"detail": "Unknown webhook"}


def r_custom_endpoints(m, q, body):
    endpoints = [
        {"id": "ep-local", "name": "本機 Ollama", "base_url": "http://127.0.0.1:11434/v1", "model": "qwen3:32b", "models": ["qwen3:32b", "llama4:16b"], "api_mode": "openai", "context_length": 32768, "discover_models": True, "has_api_key": False, "api_key_preview": None, "is_current": False, "source": "user"},
        {"id": "ep-proxy", "name": "公司代理", "base_url": "https://llm.example.com/v1", "model": "gpt-5", "models": ["gpt-5"], "api_mode": "openai", "context_length": 128000, "discover_models": False, "has_api_key": True, "api_key_preview": "sk-…7c1d", "is_current": False, "source": "user"},
    ]
    return 200, {"endpoints": endpoints, "current": {"provider": STATE["model"]["provider"], "model": STATE["model"]["model"], "base_url": None}}


def r_custom_endpoint_validate(m, q, body):
    return 200, {"ok": True, "reachable": True, "message": "端點可用，已找到 2 個模型", "models": ["qwen3:32b", "llama4:16b"], "resolved_base_url": (body or {}).get("base_url") or "http://127.0.0.1:11434/v1"}


def r_oauth_start(m, q, body):
    return 200, {"flow": "device_code", "session_id": "sess-oauth-1", "user_code": "WXYZ-1234", "verification_url": "https://nousresearch.com/device", "expires_in": 600, "poll_interval": 5}


def r_oauth_submit(m, q, body):
    return 200, {"ok": True, "status": "connected", "account_email": "wai@example.com", "message": "已連結"}


def r_oauth_poll(m, q, body):
    return 200, {"status": "pending", "session_id": "sess-oauth-1", "retryable": True}


def r_terminal_backends(m, q, body):
    return 200, {
        "active": "local",
        "backends": [
            {"name": "local", "label": "本機", "description": "在這台機器上直接執行", "active": True, "status": "ready", "detail": None},
            {"name": "docker", "label": "Docker", "description": "在容器內執行", "active": False, "status": "unavailable", "detail": "找不到 docker 執行檔"},
            {"name": "daytona", "label": "Daytona", "description": "雲端沙箱", "active": False, "status": "not_configured", "detail": "尚未設定 DAYTONA_API_KEY"},
        ],
    }


def r_terminal_backend(m, q, body):
    return ok(backend=(body or {}).get("backend") or "local")


def r_skill_lock(m, q, body):
    body = body or {}
    for skill in STATE["skills"]:
        if skill["name"] == body.get("name"):
            skill["locked"] = bool(body.get("locked"))
            return ok(name=skill["name"], locked=skill["locked"])
    return 404, {"detail": "Skill not found"}


def r_skill_hub_updates(m, q, body):
    return 200, {"updates": [
        {"name": "release-notes", "identifier": "nous/release-notes", "source": "hub"},
        {"name": "ui-audit", "identifier": "community/ui-audit", "source": "hub"},
    ]}


#: The hub skills the mock knows about, the way the real hub reports the
#: rows its sources carry.
HUB_SKILLS = [
    {
        "name": "release-notes",
        "description": "把這次改動寫成使用者文件。",
        "source": "github",
        "identifier": "nous/release-notes",
        "trust_level": "builtin",
        "repo": "https://github.com/nous/release-notes",
        "tags": ["docs", "release"],
    },
    {
        "name": "ui-audit",
        "description": "掃描介面並回報可及性問題。",
        "source": "community",
        "identifier": "community/ui-audit",
        "trust_level": "community",
        "repo": None,
        "tags": ["audit", "ui"],
    },
]


def r_skill_hub_sources(m, q, body):
    return 200, {
        "sources": [
            {"id": "hermes-index", "label": "Hermes Index", "available": True, "searchable": True},
            {"id": "github", "label": "GitHub", "available": True, "searchable": True},
            {"id": "clawhub", "label": "ClawHub", "available": False, "searchable": False},
        ],
        "index_available": True,
        "featured": HUB_SKILLS[:1],
        "installed": {
            "nous/release-notes": {
                "name": "release-notes",
                "trust_level": "builtin",
                "scan_verdict": "safe",
            },
        },
    }


def r_skill_hub_search(m, q, body):
    query = (q.get("q") or [""])[0].strip()
    if not query:
        return 200, {"results": [], "source_counts": {}, "timed_out": [], "installed": {}}
    needle = query.lower()
    results = [
        row for row in HUB_SKILLS
        if needle in row["name"].lower()
        or needle in row["description"].lower()
        or any(needle in tag.lower() for tag in row["tags"])
    ]
    counts = {}
    for row in results:
        counts[row["source"]] = counts.get(row["source"], 0) + 1
    return 200, {
        "results": results,
        "source_counts": counts,
        "timed_out": [],
        "installed": {
            "nous/release-notes": {
                "name": "release-notes",
                "trust_level": "builtin",
                "scan_verdict": "safe",
            },
        },
    }


def r_skill_hub_official(m, q, body):
    return 200, {"skills": [
        {
            "category": "docs",
            "description": "把這次改動寫成使用者文件。",
            "identifier": "nous/release-notes",
            "installed": True,
            "name": "release-notes",
            "tags": ["docs"],
        },
    ]}


def r_skill_hub_preview(m, q, body):
    identifier = (q.get("identifier") or [""])[0]
    row = next((r for r in HUB_SKILLS if r["identifier"] == identifier), None)
    if row is None:
        return 404, {"detail": "Skill not found in the hub"}
    return 200, {
        "name": row["name"],
        "description": row["description"],
        "source": row["source"],
        "identifier": row["identifier"],
        "trust_level": row["trust_level"],
        "repo": row["repo"],
        "tags": row["tags"],
        "skill_md": "---\nname: " + row["name"] + "\n---\n\n" + row["description"] + "\n",
        "files": ["SKILL.md"],
    }


def r_skill_hub_scan(m, q, body):
    identifier = (q.get("identifier") or [""])[0]
    row = next((r for r in HUB_SKILLS if r["identifier"] == identifier), None)
    if row is None:
        return 404, {"detail": "Skill not found in the hub"}
    # A community skill is the one the desktop warns about.
    cautious = row["trust_level"] == "community"
    return 200, {
        "name": row["name"],
        "identifier": row["identifier"],
        "source": row["source"],
        "trust_level": row["trust_level"],
        "verdict": "caution" if cautious else "safe",
        "summary": "需要確認後才能安裝" if cautious else "沒有發現問題",
        "policy": "ask" if cautious else "allow",
        "policy_reason": "社群來源，請先確認內容" if cautious else None,
        "findings": ([{
            "severity": "medium",
            "category": "network",
            "file": "SKILL.md",
            "line": 3,
            "description": "技能會連到外部服務。",
        }] if cautious else []),
        "severity_counts": ({"critical": 0, "high": 0, "medium": 1, "low": 0} if cautious
                            else {"critical": 0, "high": 0, "medium": 0, "low": 0}),
    }


#: The memory provider OAuth connect the mock is holding.
MEMORY_OAUTH = {"state": "idle", "connected": False, "auth": None, "detail": "", "polls": 0}

#: The profile archives the mock has staged, keyed by the path the gateway
#: wrote to. The real service keeps them on its own filesystem.
PROFILE_ARCHIVES: dict = {}
#: The staged uploads, keyed by the path the gateway answered with.
STAGED_UPLOADS: dict = {}


def r_profile_export(m, q, body):
    name = unquote(m.group("name"))
    path = "/tmp/hermes-uploads/%s-archive.tar.gz" % name
    # A real archive, so the download answers with the bytes it claims to.
    PROFILE_ARCHIVES[path] = gzip.compress(
        ("profile: %s\n" % name).encode("utf-8")
    )
    return 200, {"ok": True, "archive": path}


def r_profile_export_download(m, q, body):
    name = unquote(m.group("name"))
    path = "/tmp/hermes-uploads/%s-archive.tar.gz" % name
    payload = PROFILE_ARCHIVES.get(path)
    if payload is None:
        return 404, {"detail": "No export found for %s" % name}
    # The real answer is a gzip file, not JSON, so the bytes go out as they are.
    return 200, payload, "application/gzip"


def r_profile_import(m, q, body):
    body = body or {}
    archive = (body.get("archive") or "").strip()
    if not archive:
        return 400, {"detail": "archive path is required"}
    if archive not in PROFILE_ARCHIVES and archive not in STAGED_UPLOADS:
        return 404, {"detail": "No such archive on the gateway: %s" % archive}
    name = (body.get("name") or "").strip() or archive.rsplit("/", 1)[-1].replace("-archive.tar.gz", "")
    return 200, {"ok": True, "name": name, "path": "/tmp/hermes-profiles/%s" % name, "desktop": None}


def r_profile_setup_command(m, q, body):
    name = unquote(m.group("name"))
    return 200, {
        "profile": name,
        "command": "hermes profile import %s-archive.tar.gz" % name,
    }


def r_chat_file_upload(m, q, body):
    # The gateway stages the file under the active profile and answers with the
    # path it wrote to; the client never chooses a server path.
    name = "%s-upload.tar.gz" % uuid.uuid4().hex[:8]
    path = "/tmp/hermes-uploads/%s" % name
    STAGED_UPLOADS[path] = b"archive"
    return 200, {"ok": True, "path": path, "size": len(STAGED_UPLOADS[path])}


def r_toolset_post_setup(m, q, body):
    body = body or {}
    return ok(name="tools-post-setup", pid=4312, key=body.get("key"))


def r_messaging_catalog_install(m, q, body):
    name = unquote(m.group("name"))
    return 200, {
        "ok": True,
        "plugin_name": "%s-plugin" % name,
        "platforms": [name],
        "warnings": [],
    }


def r_memory_provider_oauth_start(m, q, body):
    # The connect is pending until the status endpoint is polled.
    MEMORY_OAUTH["state"] = "pending"
    MEMORY_OAUTH["polls"] = 0
    return 200, dict(MEMORY_OAUTH)


def r_memory_provider_oauth_status(m, q, body):
    MEMORY_OAUTH["polls"] = MEMORY_OAUTH.get("polls", 0) + 1
    # The grant lands on the second poll, the way a reader who confirmed the
    # browser flow would see it.
    if MEMORY_OAUTH.get("polls", 0) >= 2:
        MEMORY_OAUTH["state"] = "connected"
        MEMORY_OAUTH["connected"] = True
        MEMORY_OAUTH["auth"] = "oauth"
    return 200, dict(MEMORY_OAUTH)


def r_skill_hub_action(m, q, body):
    body = body or {}
    return ok(name=body.get("identifier") or body.get("name"), pid=4312)


def r_mcp_oauth_flow(m, q, body):
    name = unquote(m.group("name")) if m.groupdict().get("name") else "github"
    return 200, {"flow_id": "flow-1", "server_name": name, "status": "pending", "authorization_url": "https://mcp.example.com/oauth/authorize?flow=flow-1", "error": None}


def r_mcp_test(m, q, body):
    name = unquote(m.group("name"))
    return 200, {"ok": True, "error": None, "tools": [{"name": "create_issue", "description": "建立議題"}, {"name": "list_prs", "description": "列出 PR"}], "prompts": 0, "resources": 0}


def r_mcp_tools(m, q, body):
    return 200, {"tools": [{"name": "create_issue", "description": "建立議題", "enabled": True}, {"name": "list_prs", "description": "列出 PR", "enabled": True}]}


def r_mcp_server_update(m, q, body):
    return ok()


# --------------------------------------------------------------------------- routes


def r_status(m, q, body):
    return 200, {
        "version": "0.23.1",
        "release_date": "2026.9.24",
        "config_version": 53,
        "hermes_home": "/Users/you/.hermes",
        "active_sessions": 1,
        "gateway_running": True,
        "gateway_state": "running",
        "gateway_shared_with": ["default"],
        "gateway_updated_at": ago(hours=9),
        # A gateway that hands out a deployment token does not need the app to
        # sign in: the token is the credential. `MOCK_DEPLOYMENT_TOKEN` says
        # one exists, so the status must not ask for a browser sign-in.
        "auth_required": AUTH_ON and not HIDE_AUTH and not DEPLOYMENT_TOKEN,
        "auth_providers": ["basic"] if AUTH_ON else [],
        "auth_flows": ["cookie", "native_pkce"] if AUTH_ON else [],
        "overall": "ok",
    }


def r_web_access(m, q, body):
    return 200, {
        "enabled": True,
        "gateway": {"state": "serving", "url": f"http://127.0.0.1:{PORT}", "reason": None},
        "lan_address": "192.168.1.24",
        "port": PORT,
        "mode": "lan",
        "public_url": None,
        "nous_signed_in": True,
    }


def numeric_flags(row):
    if SPARSE_FLAGS:
        out = dict(row)
        for key in ("scheduler_owned", "is_active", "pinned"):
            out.pop(key, None)
        row = out
    if not NUMERIC_FLAGS:
        return row
    out = dict(row)
    for key in ("archived", "pinned", "hidden", "unread", "is_active", "scheduler_owned", "is_default_profile"):
        if isinstance(out.get(key), bool):
            out[key] = 1 if out[key] else 0
    return out


def r_sessions(m, q, body):
    refresh_unread_flags()
    archived = (q.get("archived", ["exclude"])[0] or "exclude").lower()
    rows = list(STATE["sessions"])
    if archived == "exclude":
        rows = [r for r in rows if not r.get("archived")]
    elif archived == "only":
        rows = [r for r in rows if r.get("archived")]
    rows.sort(key=lambda r: r["last_active"], reverse=True)
    limit = int(q.get("limit", ["40"])[0])
    offset = int(q.get("offset", ["0"])[0])
    page = [numeric_flags(row) for row in rows[offset:offset + limit]]
    return 200, {
        "sessions": page,
        "total": len(rows),
        "limit": limit,
        "offset": offset,
        "profile_totals": {"default": len(rows)},
    }


def r_sidebar(m, q, body):
    refresh_unread_flags()
    rows = [r for r in STATE["sessions"] if not r.get("archived")]
    rows.sort(key=lambda r: r["last_active"], reverse=True)
    return 200, {
        "recents": {"sessions": [r for r in rows if not r.get("scheduler_owned") and r.get("source") != "messaging"], "failed": False, "retry": False},
        "cron": {"sessions": [r for r in rows if r.get("scheduler_owned")], "failed": False, "retry": False},
        "messaging": {"sessions": [r for r in rows if r.get("source") == "messaging"], "failed": False, "retry": False},
    }


def r_session(m, q, body):
    row = find_session(m.group("id"))
    if not row:
        return 404, {"detail": "Session not found"}
    return 200, row


def r_session_messages(m, q, body):
    sid = m.group("id")
    if not find_session(sid):
        return 404, {"detail": "Session not found"}
    messages = STATE["messages"].get(sid, [])
    limit = int((q.get("limit") or [len(messages)])[0] or len(messages))
    order = (q.get("order") or ["oldest"])[0]
    offset = int((q.get("offset") or ["0"])[0])
    before = (q.get("before_cursor") or [None])[0]

    def numbered(row):
        try:
            return int(row.get("id"))
        except (TypeError, ValueError):
            return None

    if before:
        # "before:<row_id>" — the page of rows older than that row: the
        # gateway pages the transcript backward with a cursor
        # (persistence/.../transcript_paging.py).
        try:
            before_id = int(str(before).split(":", 1)[1])
        except (IndexError, ValueError):
            return 400, {"detail": "invalid before_cursor"}
        older = [r for r in messages if numbered(r) is not None and numbered(r) < before_id]
        page = older[-limit:] if limit else []
        first = numbered(page[0]) if page else None
        has_more = first is not None and any(numbered(r) is not None and numbered(r) < first for r in messages)
        next_cursor = f"before:{first}" if has_more else None
    else:
        # `order=latest` is the newest page, still chronological — what the
        # app opens a conversation on; an explicit offset pages from the
        # start, the way the gateway anchors explicit reads.
        base = messages[offset:] if offset else messages
        if order == "latest":
            page = base[-limit:] if limit else []
        else:
            page = base[:limit] if limit else base
        first = numbered(page[0]) if page else None
        has_more = order == "latest" and first is not None and any(
            numbered(r) is not None and numbered(r) < first for r in messages)
        next_cursor = f"before:{first}" if has_more else None
    # Reactions live apart from the rows (REACTIONS); the gateway serves
    # them inside each row's display metadata, so merge them in here the
    # same way and a reload shows them.
    served = []
    for msg in page:
        rx = reactions_for(sid, msg.get("id"))
        if rx:
            msg = dict(msg)
            meta = dict(msg.get("display_metadata") or {})
            meta["reactions"] = rx
            msg["display_metadata"] = meta
        served.append(msg)
    pagination = {"limit": limit, "offset": offset, "order": order, "returned": len(page)}
    if before or order == "latest":
        # The gateway reports the backward-paging state on latest-style
        # reads (web_routers/sessions.py get_session_messages).
        pagination["has_more"] = has_more
        pagination["next_cursor"] = next_cursor
    return 200, {
        "session_id": sid,
        "messages": served,
        "profile": "default",
        "pagination": pagination,
    }


def r_session_search(m, q, body):
    needle = (q.get("q", [""])[0] or "").lower()
    results = []
    for row in STATE["sessions"]:
        haystack = " ".join([row.get("title") or "", row.get("preview") or ""]).lower()
        if needle and needle in haystack:
            results.append({
                "session_id": row["id"],
                "snippet": row.get("preview"),
                "model": row.get("model"),
                "role": "assistant",
                "source": row.get("source"),
                "session_started": row.get("started_at"),
                "last_active": row.get("last_active"),
                "archived": row.get("archived"),
                "title": row.get("title"),
            })
    return 200, {"results": results}


def r_session_patch(m, q, body):
    row = find_session(m.group("id"))
    if not row:
        return 404, {"detail": "Session not found"}
    body = body or {}
    # The gateway refuses an unfenced write (hermes_cli/web_server_sessions.py):
    # a write without request_id + expected_revision is answered with 409.
    if not body.get("request_id") or body.get("expected_revision") is None:
        return 409, {"detail": "mutation_identity_required"}
    for key in ("title", "pinned", "archived", "hidden"):
        if key in body:
            row[key] = body[key]
    if "unread" in body:
        # The gateway stores a watermark, never the flag
        # (set_session_read: last_read_at = now when read, 0 when unread);
        # the listing derives the flag from it.
        row["last_read_at"] = 0.0 if body["unread"] else now_iso()
        row["unread"] = bool(body["unread"])
    if "project_membership" in body:
        # The membership write (persistence/authority/runtime.py
        # parse_project_membership): assigned carries exactly a project id,
        # detached and auto carry nothing; an unknown or archived project is
        # refused as invalid_project.
        membership = body["project_membership"]
        if not isinstance(membership, dict):
            return 400, {"detail": "invalid_params"}
        state = membership.get("state")
        if state == "assigned":
            if set(membership) != {"state", "project_id"} or not isinstance(membership.get("project_id"), str):
                return 400, {"detail": "invalid_params"}
            project = next((p for p in STATE["projects"] if p["id"] == membership["project_id"]), None)
            if project is None or project.get("archived"):
                return 400, {"detail": "invalid_project"}
            row["project_id"] = project["id"]
        elif state in ("detached", "auto"):
            if set(membership) != {"state"}:
                return 400, {"detail": "invalid_params"}
            row["project_id"] = "" if state == "detached" else None
        else:
            return 400, {"detail": "invalid_params"}
    return ok()


def r_session_delete(m, q, body):
    sid = m.group("id")
    # The delete reads its precondition from the query, not from a body.
    if not q.get("request_id") or q.get("expected_revision") is None:
        return 409, {"detail": "mutation_identity_required"}
    with LOCK:
        STATE["sessions"] = [r for r in STATE["sessions"] if r["id"] != sid]
        STATE["messages"].pop(sid, None)
    return ok(deleted=1)


def r_session_mutation_snapshot(m, q, body):
    row = find_session(m.group("id"))
    if not row:
        # An absent anchor has revision zero by the owner's storage contract.
        return 200, {"session_id": m.group("id"), "exists": False, "runtime_revision": 0, "runtime_generation": None, "project_id": None}
    return 200, {
        "session_id": row["id"],
        "exists": True,
        "runtime_revision": int(row.get("runtime_revision", 5)),
        "runtime_generation": row.get("runtime_generation"),
        "project_id": row.get("project_id"),
    }


def r_profile_sessions(m, q, body):
    refresh_unread_flags()
    archived = (q.get("archived", ["exclude"])[0] or "exclude").lower()
    rows = list(STATE["sessions"])
    if archived == "exclude":
        rows = [r for r in rows if not r.get("archived")]
    elif archived == "only":
        rows = [r for r in rows if r.get("archived")]
    source = (q.get("source", [""])[0] or "").strip()
    if source:
        rows = [r for r in rows if (r.get("source") or "") == source]
    excluded = [s for s in ((q.get("exclude_sources", [""])[0] or "").split(",")) if s]
    if excluded:
        rows = [r for r in rows if (r.get("source") or "") not in excluded]
    if (q.get("order", ["recent"])[0] or "recent") == "created":
        rows.sort(key=lambda r: r["started_at"], reverse=True)
    else:
        rows.sort(key=lambda r: r["last_active"], reverse=True)
    limit = int(q.get("limit", ["40"])[0])
    offset = int(q.get("offset", ["0"])[0])
    page = [numeric_flags(row) for row in rows[offset:offset + limit]]
    return 200, {
        "sessions": page,
        "total": len(rows),
        "limit": limit,
        "offset": offset,
        "profile_totals": {"default": len(rows)},
        "errors": [],
        "storage": {},
    }


def r_session_pull_requests(m, q, body):
    ids = (body or {}).get("ids") or []
    found = {}
    for sid in ids:
        row = find_session(sid)
        if row and row.get("pull_request"):
            found[sid] = row["pull_request"]
    return 200, {"pull_requests": found, "scanned": list(ids)}


MOA_STATE = {
    "default_preset": "default",
    "active_preset": "",
    "presets": {
        "default": {
            "reference_models": [{"provider": "nous", "model": "hermes-4", "enabled": True}],
            "aggregator": {"provider": "nous", "model": "hermes-4", "enabled": True},
            "reference_temperature": 0,
            "aggregator_temperature": 0,
            "enabled": True,
            "degraded_reference_policy": "loud",
            "reference_timeout": None,
        }
    },
    "reference_models": [{"provider": "nous", "model": "hermes-4", "enabled": True}],
    "aggregator": {"provider": "nous", "model": "hermes-4", "enabled": True},
    "reference_temperature": 0,
    "aggregator_temperature": 0,
    "enabled": True,
    "degraded_reference_policy": "loud",
    "reference_timeout": None,
}


def r_moa_get(m, q, body):
    return 200, json.loads(json.dumps(MOA_STATE))


def r_moa_put(m, q, body):
    payload = body or {}
    for key in ("default_preset", "active_preset", "presets", "reference_models", "aggregator",
                "reference_temperature", "aggregator_temperature", "enabled",
                "degraded_reference_policy", "reference_timeout"):
        if key in payload:
            MOA_STATE[key] = payload[key]
    return 200, dict({"ok": True}, **json.loads(json.dumps(MOA_STATE)))


def r_recommended_default(m, q, body):
    provider = (q.get("provider", [""])[0] or "").strip()
    if provider.lower() == "nous":
        return 200, {"provider": "nous", "model": "hermes-4", "free_tier": True}
    return 200, {"provider": provider, "model": "", "free_tier": None}


def r_nous_handoff(m, q, body):
    return 200, {
        "state": "claimed",
        "lines": ["你的免費層應用已移到這個帳號。"],
        "account_email": "wai@example.com",
        "connectors_kind": "managed",
        "moved_toolkits": ["github"],
        "dropped_toolkits": [],
        "probably_moved": True,
        "updated_at": "t1",
    }


def r_debug_share(m, q, body):
    if not (body or {}).get("consent"):
        return 400, {"detail": "Debug share requires explicit consent (consent: true)"}
    return 200, {
        "ok": True,
        "urls": {"Report": "https://paste.rs/mock1234"},
        "failures": {},
        "redacted": True,
        "auto_delete_seconds": 21600,
    }


def r_web_access_restart(m, q, body):
    return 200, {"enabled": True, "gateway_state": "serving", "gateway_url": "http://127.0.0.1:%d" % PORT, "lan_address": "192.168.1.24", "public_url": None, "port": PORT, "mode": "lan", "nous_signed_in": True, "restart_started": True, "restart_pid": 4242, "restart_busy": False, "restart_error": None}


def r_model_info(m, q, body):
    return 200, {
        "model": STATE["model"]["model"],
        "provider": STATE["model"]["provider"],
        "auto_context_length": 200_000,
        "config_context_length": None,
        "effective_context_length": 200_000,
    }


def r_model_options(m, q, body):
    current = STATE["model"]["provider"]
    return 200, {
        "model": STATE["model"]["model"],
        "provider": current,
        "providers": [
            {"slug": "anthropic", "name": "Anthropic", "models": ["claude-sonnet-4-5", "claude-opus-4-1", "claude-haiku-4-5", "claude-opus-5"], "total_models": 4, "is_current": current == "anthropic", "source": "catalog", "auth_type": "api_key", "authenticated": True, "key_env": "ANTHROPIC_API_KEY", "featured_models": ["claude-sonnet-4-5"]},
            {"slug": "openai", "name": "OpenAI", "models": ["gpt-5", "gpt-5-mini", "o4", "gpt-6"], "total_models": 4, "is_current": current == "openai", "source": "catalog", "auth_type": "api_key", "authenticated": True, "key_env": "OPENAI_API_KEY", "featured_models": ["gpt-5"]},
            {"slug": "nous", "name": "Nous", "models": ["hermes-4-70b", "hermes-4-14b"], "total_models": 2, "is_current": current == "nous", "source": "catalog", "auth_type": "oauth", "authenticated": False, "warning": "尚未登入 Nous 帳號", "free_tier": True},
            {"slug": "ollama", "name": "Ollama（本機）", "models": ["qwen3:32b", "llama4:16b"], "total_models": 2, "is_current": current == "ollama", "source": "local", "auth_type": "none", "authenticated": True, "api_url": "http://127.0.0.1:11434"},
        ],
    }


def r_model_set(m, q, body):
    # 設定頁的全域指派：缺 scope/provider/model 鍵回 422，scope 值非法回 400；
    # auxiliary 空 task 重指派所有既有槽，有名 task 只改該槽，只寫 provider/model。
    body = body or {}
    if "scope" not in body or not body.get("provider") or not body.get("model"):
        return 422, {"ok": False, "detail": "scope, provider and model are required"}
    scope = body["scope"]
    if scope not in ("main", "auxiliary"):
        return 400, {"ok": False, "detail": "scope must be main or auxiliary"}
    with LOCK:
        if scope == "main":
            STATE["model"] = {"provider": body["provider"], "model": body["model"]}
        else:
            task = body.get("task") or ""
            for row in STATE["auxiliary_tasks"]:
                if task and row["task"] != task:
                    continue
                row["provider"] = body["provider"]
                row["model"] = body["model"]
    return ok(scope=scope, provider=body["provider"], model=body["model"])


def r_skills(m, q, body):
    return 200, STATE["skills"]


def r_skill_content(m, q, body):
    name = q.get("name", [""])[0]
    skill = next((s for s in STATE["skills"] if s["name"] == name), None)
    if not skill:
        return 404, {"detail": f"Skill '{name}' not found"}
    content = (
        f"---\nname: {name}\ndescription: {skill.get('description') or ''}\n"
        f"category: {skill.get('category') or ''}\n---\n\n"
        f"# {name}\n\n{skill.get('description') or ''}\n\n"
        "## 步驟\n\n1. 先讀懂目標與限制\n2. 產生具體、可驗證的結果\n3. 回報你做了什麼與沒做什麼\n"
    )
    return 200, {"name": name, "content": content, "path": f"/Users/you/.hermes/skills/{name}/SKILL.md"}


def r_skill_toggle(m, q, body):
    body = body or {}
    for skill in STATE["skills"]:
        if skill["name"] == body.get("name"):
            if skill.get("locked"):
                return 409, {"detail": "這個技能是內建且鎖定的，無法停用"}
            skill["enabled"] = bool(body.get("enabled"))
            return ok(name=skill["name"], enabled=skill["enabled"])
    return 404, {"detail": "Skill not found"}


def r_toolsets(m, q, body):
    return 200, STATE["toolsets"]


def r_toolset_put(m, q, body):
    name = unquote(m.group("name"))
    body = body or {}
    for toolset in STATE["toolsets"]:
        if toolset["name"] == name:
            toolset["enabled"] = bool(body.get("enabled"))
            return ok(name=name, enabled=toolset["enabled"])
    return 404, {"detail": "Toolset not found"}


def r_mcp_servers(m, q, body):
    return 200, {"servers": STATE["mcp_servers"]}


def r_mcp_enabled(m, q, body):
    name = unquote(m.group("name"))
    body = body or {}
    for server in STATE["mcp_servers"]:
        if server["name"] == name:
            server["enabled"] = bool(body.get("enabled"))
            return ok(name=name, enabled=server["enabled"])
    return 404, {"detail": "MCP server not found"}


def r_profiles(m, q, body):
    return 200, {"profiles": STATE["profiles"]}


def r_soul_get(m, q, body):
    name = unquote(m.group("name"))
    content = STATE["souls"].get(name)
    if content is None:
        return 404, {"detail": "Profile not found"}
    return 200, {"content": content, "exists": True}


def r_soul_put(m, q, body):
    name = unquote(m.group("name"))
    if name not in STATE["souls"]:
        return 404, {"detail": "Profile not found"}
    STATE["souls"][name] = (body or {}).get("content") or ""
    return ok()


def r_cron_jobs(m, q, body):
    return 200, STATE["cron_jobs"]


def r_cron_job(m, q, body):
    job = next((j for j in STATE["cron_jobs"] if j["id"] == unquote(m.group("id"))), None)
    if not job:
        return 404, {"detail": "Job not found"}
    return 200, job


def r_cron_create(m, q, body):
    body = body or {}
    job = {
        "id": f"job-{uuid.uuid4().hex[:8]}",
        "name": body.get("name") or "新例程",
        "prompt": body.get("prompt") or "",
        "schedule": {"kind": "cron", "expr": body.get("schedule") or "0 9 * * *", "display": body.get("schedule") or "0 9 * * *"},
        "schedule_display": body.get("schedule") or "0 9 * * *",
        "enabled": True,
        "deliver": body.get("deliver") or "origin",
        "model": body.get("model"),
        "provider": body.get("provider"),
        "skills": body.get("skills") or [],
        "script": body.get("script"),
        "no_agent": bool(body.get("no_agent")),
        "profile": body.get("profile") or "default",
        "state": "scheduled",
        "repeat": {"times": None, "completed": 0},
        "catch_up": bool(body.get("catch_up")),
        "context_from": body.get("context_from") or [],
        "last_run_at": None,
        "last_status": None,
        "last_error": None,
        "last_delivery_error": None,
        "last_run_silent": False,
        "failure_streak": 0,
        "next_run_at": ahead(hours=12),
        "latest_execution": None,
        "created_at": iso(NOW),
    }
    with LOCK:
        STATE["cron_jobs"].append(job)
    return 200, job


def r_cron_update(m, q, body):
    job = next((j for j in STATE["cron_jobs"] if j["id"] == unquote(m.group("id"))), None)
    if not job:
        return 404, {"detail": "Job not found"}
    body = body or {}
    for key in ("name", "prompt", "deliver", "model", "provider", "skills", "script", "no_agent", "profile", "catch_up", "context_from"):
        if key in body:
            job[key] = body[key]
    if "schedule" in body:
        value = body["schedule"]
        if isinstance(value, str):
            job["schedule"] = {"kind": "cron", "expr": value, "display": value}
            job["schedule_display"] = value
        elif isinstance(value, dict):
            job["schedule"] = value
            job["schedule_display"] = value.get("display") or job.get("schedule_display")
    if "enabled" in body:
        job["enabled"] = bool(body["enabled"])
        job["state"] = "scheduled" if job["enabled"] else "paused"
    return 200, job


def r_cron_delete(m, q, body):
    jid = unquote(m.group("id"))
    with LOCK:
        before = len(STATE["cron_jobs"])
        STATE["cron_jobs"] = [j for j in STATE["cron_jobs"] if j["id"] != jid]
    if len(STATE["cron_jobs"]) == before:
        return 404, {"detail": "Job not found"}
    return ok(deleted=1)


def r_cron_runs(m, q, body):
    jid = unquote(m.group("id"))
    job = next((j for j in STATE["cron_jobs"] if j["id"] == jid), None)
    if not job:
        return 404, {"detail": "Job not found"}
    runs = []
    for index, (status, when) in enumerate([("success", ago(hours=3)), ("success", ago(days=1)), ("failed", ago(days=2))]):
        sid = f"run-{jid}-{index}"
        runs.append(make_session(
            sid,
            f"{job['name']}（執行記錄）",
            f"例程「{job['name']}」的執行結果：{status}",
            "/Users/you/Projects",
            "main",
            job.get("model") or "claude-sonnet-4-5",
            job.get("provider") or "anthropic",
            when,
            scheduler_owned=True,
            cron_execution_id=f"exec-{jid}-{index}",
            source="cron",
            message_count=6,
            last_status=status,
        ))
    return 200, {"runs": runs, "limit": int(q.get("limit", ["20"])[0])}


def r_cron_action(m, q, body):
    jid = unquote(m.group("id"))
    action = m.group("action")
    job = next((j for j in STATE["cron_jobs"] if j["id"] == jid), None)
    if not job:
        return 404, {"detail": "Job not found"}
    if action == "pause":
        job["enabled"] = False
        job["state"] = "paused"
        job["next_run_at"] = None
    elif action == "resume":
        job["enabled"] = True
        job["state"] = "scheduled"
        job["next_run_at"] = ahead(hours=12)
    elif action == "trigger":
        job["last_run_at"] = iso(NOW)
        job["last_status"] = "running"
        job["state"] = "running"
        job["latest_execution"] = {"id": f"exec-{uuid.uuid4().hex[:6]}", "status": "running", "delivery_outcome": None, "error": None, "claimed_at": iso(NOW)}
    elif action == "cancel":
        job["state"] = "scheduled"
        job["last_status"] = "cancelled"
        job["latest_execution"] = None
    else:
        return 404, {"detail": f"Unknown action '{action}'"}
    return 200, job


def r_platforms(m, q, body):
    return 200, {"platforms": STATE["platforms"]}


def r_webhooks(m, q, body):
    return 200, STATE["webhooks"]


def r_config_get(m, q, body):
    return 200, STATE["config"]


def r_config_put(m, q, body):
    body = body or {}
    for section, value in body.items():
        if isinstance(value, dict) and isinstance(STATE["config"].get(section), dict):
            STATE["config"][section].update(value)
        else:
            STATE["config"][section] = value
    return ok()


def r_env_get(m, q, body):
    return 200, STATE["env"]


def r_env_put(m, q, body):
    body = body or {}
    key = body.get("key")
    if not key:
        return 400, {"detail": "key is required"}
    value = body.get("value") or ""
    row = STATE["env"].setdefault(key, {"description": key, "category": "other", "is_password": False, "advanced": False, "tools": []})
    row["is_set"] = bool(value)
    row["redacted_value"] = (value[:4] + "…" + value[-2:]) if value and row.get("is_password") else (value or None)
    return ok(key=key, is_set=row["is_set"])


def r_memory(m, q, body):
    return 200, {
        "active": STATE["memory"]["active"],
        "builtin_files": STATE["memory"]["builtin_files"],
        "providers": [
            {"name": "builtin", "description": "內建檔案記憶", "available": True, "configured": True, "status": "active"},
            {"name": "hindsight", "description": "外部記憶服務", "available": True, "configured": False, "status": "not_configured"},
        ],
    }


def r_curator(m, q, body):
    return 200, STATE["curator"]


def r_logs(m, q, body):
    lines = [
        "2026-12-04 14:02:11 INFO  gateway listening on 127.0.0.1:49272",
        "2026-12-04 14:03:02 INFO  session.resume sess-ios-port generation=14",
        "2026-12-04 14:03:04 INFO  prompt.submit accepted submission=9f2c",
        "2026-12-04 14:03:19 WARN  tool terminal exceeded soft timeout (120s)",
        "2026-12-04 14:04:01 ERROR cron job-backup failed: 磁碟空間不足",
        "2026-12-04 14:05:27 INFO  message.complete sess-ios-port status=ok",
    ]
    level = (q.get("level", [None])[0] or "").upper()
    if level:
        lines = [line for line in lines if f" {level} " in line]
    limit = int(q.get("lines", ["200"])[0])
    return 200, {"file": "/Users/you/.hermes/logs/gateway.log", "lines": lines[-limit:]}


def r_learning_graph(m, q, body):
    return 200, {
        "nodes": [
            {"id": "n-hermes-ios", "label": "Hermes iOS 移植", "kind": "topic", "category": "project", "useCount": 18, "state": "active", "pinned": True, "timestamp": ago(days=1)},
            {"id": "n-cronjob", "label": "CronJob 解碼", "kind": "fact", "category": "code", "useCount": 7, "state": "active", "pinned": False, "timestamp": ago(hours=2)},
            {"id": "n-gateway-auth", "label": "閘道器認證", "kind": "fact", "category": "ops", "useCount": 5, "state": "active", "pinned": False, "timestamp": ago(hours=6)},
            {"id": "n-design", "label": "Portal 配色", "kind": "topic", "category": "design", "useCount": 3, "state": "active", "pinned": False, "timestamp": ago(days=2)},
            {"id": "n-user-pref", "label": "偏好：繁體中文", "kind": "preference", "category": "user", "useCount": 42, "state": "active", "pinned": True, "timestamp": ago(days=20)},
        ],
        "edges": [
            {"source": "n-hermes-ios", "target": "n-cronjob", "weight": 0.9},
            {"source": "n-hermes-ios", "target": "n-gateway-auth", "weight": 0.7},
            {"source": "n-hermes-ios", "target": "n-design", "weight": 0.5},
            {"source": "n-user-pref", "target": "n-hermes-ios", "weight": 0.3},
        ],
        "clusters": {"project": 1, "code": 1, "ops": 1, "design": 1, "user": 1},
        "memory": [
            {"source": "user", "title": "使用者偏好", "content": "回覆使用繁體中文；先讀檔案再下結論。", "fingerprint": "fp-user-pref", "timestamp": ago(days=20)},
            {"source": "session", "title": "閘道器票證", "content": "原生票證是單次使用，每次請求都要重鑄。", "fingerprint": "fp-ticket", "timestamp": ago(hours=6)},
        ],
    }


def r_learning_node(m, q, body):
    node_id = q.get("id", q.get("node_id", [""]))[0]
    content = {
        "n-hermes-ios": "把 Hermes desktop 的設計與功能移植到 iOS，介面重新設計成符合 iOS 直覺。",
        "n-cronjob": "後端 deliver 是字串、schedule 是物件，模型必須寬鬆解碼。",
        "n-gateway-auth": "loopback 走原生票證；手機要走 token 或 OAuth。",
        "n-design": "品牌主藍 #0000F2，八個強調色。",
        "n-user-pref": "回覆使用繁體中文。",
    }.get(node_id, "（沒有這個節點的內容）")
    return 200, {"id": node_id, "content": content, "kind": "fact", "ok": True}


def r_fs_list(m, q, body):
    path = q.get("path", [""])[0]
    entries = STATE["tree"].get(path)
    if entries is None:
        return 200, {"entries": [], "error": "ENOENT"}
    return 200, {"entries": entries}


def r_fs_read(m, q, body):
    path = q.get("path", [""])[0]
    blob = BINARIES.get(path)
    if blob is not None:
        return 200, {
            "text": "",
            "byte_size": len(blob),
            "language": None,
            "mime_type": "application/pdf",
            "path": path,
            "truncated": False,
            "binary": True,
        }
    text = STATE["files"].get(path)
    if text is None:
        return 404, {"detail": "File not found"}
    language = "swift" if path.endswith(".swift") else "markdown"
    return 200, {
        "text": text,
        "byte_size": len(text.encode("utf-8")),
        "language": language,
        "mime_type": "text/plain",
        "path": path,
        "truncated": False,
        "binary": False,
    }


def r_fs_download(m, q, body):
    path = q.get("path", [""])[0]
    blob = BINARIES.get(path)
    if blob is not None:
        return 200, blob, "application/pdf"
    text = STATE["files"].get(path)
    if text is None:
        return 404, {"detail": "File not found"}
    return 200, text.encode("utf-8")


def r_fs_read_data_url(m, q, body):
    path = q.get("path", [""])[0]
    blob = BINARIES.get(path)
    mime = "application/pdf"
    if blob is None:
        text = STATE["files"].get(path)
        if text is None:
            return 404, {"detail": "File not found"}
        blob, mime = text.encode("utf-8"), "text/plain"
    return 200, {"dataUrl": f"data:{mime};base64," + base64.b64encode(blob).decode()}


def r_git_pr_list(m, q, body):
    # The pull requests of a repository's branches
    # (hermes_cli/web_git.py::review_pr_list): the gateway asks `gh` about the
    # branches it was given, plus the pull requests a conversation recovered
    # from its transcript. Without `gh` — or without a GitHub remote — there
    # is nothing to badge, and the gateway says so with `ghReady: false`.
    body = body or {}
    branches = [str(b) for b in (body.get("branches") or []) if b]
    numbers = [int(n) for n in (body.get("numbers") or []) if n]
    if not branches and not numbers:
        return 200, {"ghReady": False, "prs": []}
    prs = [
        row for row in STATE["pull_requests"]
        if row["branch"] in branches or row["number"] in numbers
    ]
    return 200, {"ghReady": True, "prs": prs}


def r_git_review_list(m, q, body):
    scope = q.get("scope", ["uncommitted"])[0]
    files = review_scope(scope)
    base = {"uncommitted": None, "branch": "origin/main", "last_turn": "HEAD"}.get(scope)
    return 200, {"files": files, "base": base}


def r_git_review_diff(m, q, body):
    return 200, {"diff": diff_for(q.get("file", [""])[0])}


def r_git_review_action(action):
    def handler(m, q, body):
        body = body or {}
        target = body.get("file")
        for scope_files in STATE["review_files"].values():
            for row in scope_files:
                if row["path"] == target:
                    if action == "stage":
                        row["staged"] = True
                    elif action == "unstage":
                        row["staged"] = False
                    elif action == "revert":
                        scope_files.remove(row)
                        return ok(reverted=target)
                    return ok(file=target, staged=row.get("staged"))
        return 404, {"detail": "File not in review scope"}
    return handler


def r_git_branches(m, q, body):
    # The branches of a repository (hermes_cli/web_git.py::branch_list): the
    # local heads first, the remote-tracking refs that have no local head after
    # them. The route wraps them (git.py::git_branches_route).
    return 200, {"branches": STATE["git"]["branches"]}


def r_git_base_branches(m, q, body):
    # The branches a new worktree can be based on (web_git.py::base_branch_list).
    return 200, {"branches": STATE["git"]["base_branches"]}


def r_git_worktrees(m, q, body):
    # The trees of a repository (web_git.py::worktree_list), the main one first.
    return 200, {"worktrees": STATE["git"]["worktrees"]}


def _tree_epoch(row):
    """The stamp the tree sorts a conversation by (project_tree.py::_session_time)."""
    return _epoch(row.get("last_active") or row.get("started_at") or 0)


def _tree_order(row):
    """The tree's total order (project_tree.py::session_order_key)."""
    return (_tree_epoch(row), str(row.get("id") or ""))


def _tree_under(path, root):
    """Whether a path sits inside a folder."""
    path = (path or "").rstrip("/")
    root = (root or "").rstrip("/")
    return bool(root) and (path == root or path.startswith(root + "/"))


def _tree_base(path):
    """The folder's own name (project_tree.py::base_name)."""
    return (path or "").rstrip("/").split("/")[-1]


def _tree_lane(row):
    """The lane a conversation sits in (project_tree.py::_place).

    A repository's own checkout is the trunk lane "<root>::branch::<branch>";
    a linked worktree is a lane of its own, named after its folder.
    """
    cwd = (row.get("cwd") or "").rstrip("/")
    root = (row.get("git_repo_root") or "").rstrip("/")
    branch = (row.get("git_branch") or "").strip() or "main"
    for worktree in STATE["git"]["worktrees"]:
        wpath = (worktree.get("path") or "").rstrip("/")
        if not wpath or not _tree_under(cwd, wpath):
            continue
        if worktree.get("isMain"):
            return {"repo": wpath, "id": "%s::branch::%s" % (wpath, branch),
                    "label": branch, "path": wpath, "isMain": True,
                    "isKanban": False, "isGit": True}
        return {"repo": wpath, "id": wpath, "label": _tree_base(wpath),
                "path": wpath, "isMain": False, "isKanban": False, "isGit": True}
    anchor = cwd or root
    if not anchor:
        return None
    return {"repo": anchor, "id": "%s::branch::%s" % (anchor, branch),
            "label": branch, "path": anchor, "isMain": True,
            "isKanban": False, "isGit": True}


def _tree_repos(sessions, folders):
    """The repo -> lane subtree (project_tree.py::_build_repos).

    The REST route builds the tree without hydrating the lanes, so a lane
    carries no conversations and no count of its own; the repo carries the
    count. A declared folder with no conversation still shows up as a repo.
    """
    lanes = {}
    for row in sessions:
        lane = _tree_lane(row)
        if lane is None:
            continue
        entry = lanes.get(lane["id"])
        if entry is None:
            entry = dict(lane)
            entry["sessions"] = []
            lanes[lane["id"]] = entry
        entry["sessions"].append(row)
    repos = {}
    for lane in lanes.values():
        repo = repos.get(lane["repo"])
        if repo is None:
            repo = {"id": lane["repo"], "label": _tree_base(lane["repo"]),
                    "path": lane["repo"], "groups": [], "sessionCount": 0}
            repos[lane["repo"]] = repo
        repo["groups"].append({
            "id": lane["id"], "label": lane["label"], "path": lane["path"],
            "isMain": lane["isMain"], "isKanban": lane["isKanban"],
            "isGit": lane["isGit"], "sessions": [],
        })
        repo["sessionCount"] += len(lane["sessions"])
    for repo in repos.values():
        repo["groups"].sort(key=lambda group: (0 if group["isMain"] else 1, group["label"]))
    for folder in folders or []:
        path = (folder.get("path") or "").rstrip("/")
        if not path or path in repos:
            continue
        repos[path] = {"id": path, "label": _tree_base(path), "path": path,
                       "groups": [], "sessionCount": 0}
    return list(repos.values())


def _tree_node(pid, label, path, repos, sessions, preview_limit, **flags):
    """One project of the tree (project_tree.py::_project_node).

    The keys are the gateway's own camelCase ones: the phone's decoder
    leaves a camelCase key alone, so "sessionCount" and "totalCostUsd" have
    to be spelled exactly this way.
    """
    ordered = sorted(sessions, key=_tree_order, reverse=True)
    node = {
        "id": pid, "label": label, "path": path, "color": None, "icon": None,
        "isAuto": False, "isNoProject": False,
        "sessionCount": len(sessions),
        "lastActive": max((_tree_epoch(row) for row in sessions), default=0.0),
        "totalTokens": sum((row.get("input_tokens") or 0) + (row.get("output_tokens") or 0)
                           for row in sessions),
        "totalCostUsd": sum(float(row.get("actual_cost_usd") or row.get("estimated_cost_usd") or 0)
                            for row in sessions),
        "repos": repos,
        "previewSessions": ordered[:preview_limit] if preview_limit > 0 else [],
        "sessionIds": [row["id"] for row in sessions if row.get("id")],
    }
    node.update(flags)
    return node


def r_profiles_projects_tree(m, q, body):
    """The project tree (hermes_cli/web_routers/profiles.py::get_profiles_projects_tree).

    The gateway builds it with the builder the desktop reads over its socket
    (tui_gateway/project_tree.py::build_tree): a project, the folders under
    it, and the lanes -- a branch checkout or a linked worktree -- under each
    folder. The phone reads this REST route.
    """
    limit = 3
    raw = (q.get("preview_limit") or ["3"])[0]
    try:
        limit = max(0, int(raw))
    except (TypeError, ValueError):
        limit = 3

    rows = [row for row in STATE["sessions"] if not row.get("archived")]

    # A conversation belongs to the project that claims it, else to the
    # project whose folder it sits in (project_tree.py::_project_for_session).
    owned_by = {}
    for project in STATE["projects"]:
        if project.get("archived"):
            continue
        owned = []
        for row in rows:
            claimed = row.get("project_id")
            if claimed:
                if claimed == project["id"]:
                    owned.append(row)
                continue
            for folder in project.get("folders") or []:
                if _tree_under(row.get("cwd") or "", folder.get("path") or ""):
                    owned.append(row)
                    break
        owned_by[project["id"]] = owned

    claimed_ids = set()
    for owned in owned_by.values():
        claimed_ids.update(row["id"] for row in owned)

    nodes = []
    scoped = []
    for project in STATE["projects"]:
        if project.get("archived"):
            continue
        owned = owned_by[project["id"]]
        scoped.extend(row["id"] for row in owned)
        repos = _tree_repos(owned, project.get("folders"))
        nodes.append(_tree_node(
            project["id"], project.get("name") or project["id"],
            project.get("primary_path"), repos, owned, limit,
            color=project.get("color"), icon=project.get("icon")))

    # The leftovers get a project of their own, keyed by the repository they
    # sit in (project_tree.py::_auto_buckets); the rest go to the Home bucket.
    leftovers = [row for row in rows if row["id"] not in claimed_ids]
    by_root = {}
    homeless = []
    for row in leftovers:
        root = (row.get("git_repo_root") or row.get("cwd") or "").rstrip("/")
        if not root:
            homeless.append(row)
            continue
        by_root.setdefault(root, []).append(row)
    for root, owned in by_root.items():
        scoped.extend(row["id"] for row in owned)
        repos = _tree_repos(owned, [])
        nodes.append(_tree_node(root, _tree_base(root), root, repos, owned, limit, isAuto=True))
    if homeless:
        scoped.extend(row["id"] for row in homeless)
        lane = {"id": "__no_project__", "label": "Home", "path": None, "isMain": False,
                "isKanban": False, "isGit": False, "sessions": []}
        repo = {"id": "__no_project__", "label": "Home", "path": None, "groups": [lane],
                "sessionCount": len(homeless)}
        nodes.append(_tree_node("__no_project__", "Home", None, [repo], homeless, limit,
                                isNoProject=True))

    nodes.sort(key=lambda node: node.get("lastActive") or 0, reverse=True)
    return 200, {
        "projects": nodes,
        "active_id": None,
        "scoped_session_ids": scoped,
        "errors": [],
    }


def r_git_branch_switch(m, q, body):
    # The repository's own working directory moves onto a branch
    # (web_git.py::branch_switch). A branch git does not know is refused the way
    # git refuses it.
    body = body or {}
    path = body.get("path") or ""
    branch = body.get("branch") or ""
    if not path:
        return 400, {"detail": "invalid_params"}
    if not branch:
        return 400, {"detail": "Branch name is required."}
    known = any(row["name"] == branch for row in STATE["git"]["branches"])
    if not known:
        return 400, {"detail": "error: pathspec '%s' did not match any file(s) known to git" % branch}
    for row in STATE["git"]["worktrees"]:
        if row["isMain"]:
            row["branch"] = branch
    for row in STATE["git"]["branches"]:
        row["checkedOut"] = row["name"] == branch
    return 200, {"branch": branch}


def r_git_worktree_add(m, q, body):
    # A new tree on a new branch (web_git.py::worktree_add). The body carries
    # `path`, `name`, `branch` and `base`; `existingBranch` is the other mode.
    body = body or {}
    path = body.get("path") or ""
    branch = body.get("branch") or ""
    if not path or not branch:
        return 400, {"detail": "invalid_params"}
    if any(row["branch"] == branch for row in STATE["git"]["worktrees"]):
        return 400, {"detail": "fatal: a branch named '%s' already exists" % branch}
    target = path + "/.worktrees/" + branch.replace("/", "-")
    STATE["git"]["worktrees"].append(
        {"path": target, "branch": branch, "isMain": False, "detached": False, "locked": False})
    STATE["git"]["branches"].append(
        {"name": branch, "checkedOut": False, "isDefault": False, "isRemote": False,
         "worktreePath": target})
    return 200, {"path": target, "branch": branch, "repoRoot": path}


def r_git_worktree_remove(m, q, body):
    # Removing a tree keeps the branch; a locked tree refuses to go without
    # --force, and the message is what the phone reads to offer the forced
    # removal (the desktop reads the same words, entered-content.tsx).
    body = body or {}
    path = body.get("path") or ""
    worktree_path = body.get("worktreePath") or ""
    force = bool(body.get("force"))
    if not path or not worktree_path:
        return 400, {"detail": "invalid_params"}
    row = next((w for w in STATE["git"]["worktrees"] if w["path"] == worktree_path), None)
    if row is None:
        return 400, {"detail": "fatal: '%s' is not a working tree" % worktree_path}
    if row.get("locked") and not force:
        return 400, {"detail": "fatal: cannot remove locked working tree '%s'" % worktree_path}
    STATE["git"]["worktrees"] = [w for w in STATE["git"]["worktrees"] if w["path"] != worktree_path]
    return 200, {"removed": worktree_path}


def r_transcribe(m, q, body):
    return 200, {"ok": True, "transcript": "幫我看一下例程列表為什麼是空的。", "provider": "whisper"}


def r_speak(m, q, body):
    # A 0.2 s silent mono WAV, as an inline data URL.
    wav = base64.b64encode(silent_wav()).decode()
    return 200, {"ok": True, "data_url": f"data:audio/wav;base64,{wav}", "mime_type": "audio/wav", "provider": "mock"}


def silent_wav():
    rate, seconds = 8000, 0.2
    frames = int(rate * seconds)
    data = b"\x00\x00" * frames
    header = b"RIFF" + struct.pack("<I", 36 + len(data)) + b"WAVEfmt " + struct.pack("<IHHIIHH", 16, 1, 1, rate, rate * 2, 2, 16) + b"data" + struct.pack("<I", len(data))
    return header + data


def r_config_schema(m, q, body):
    return 200, {
        "fields": {
            "agent.reasoning_effort": {"type": "select", "category": "agent", "description": "推理強度", "options": ["low", "medium", "high"], "searchable": False, "clearable": False},
            "display.show_reasoning": {"type": "boolean", "category": "display", "description": "顯示思考過程"},
            "voice.max_recording_seconds": {"type": "number", "category": "voice", "description": "最長錄音秒數"},
        },
        "category_order": ["agent", "display", "voice"],
    }


def r_delegation(m, q, body):
    return 200, {
        "configured": "builtin",
        "blocked_reason": None,
        "backends": [
            {"name": "builtin", "label": "內建子代理", "description": "同一個模型處理子任務", "available": True, "builtin": True, "route_keys": ["default"]},
            {"name": "claude-code", "label": "Claude Code", "description": "交給本機的 Claude Code", "available": False, "reason": "找不到 claude 執行檔", "builtin": False, "route_keys": []},
        ],
        "model_map": {
            "options": [
                {"name": "fast", "description": "便宜快速的模型", "model": "claude-haiku-4-5", "provider": "anthropic", "reasoning_effort": "low"},
                {"name": "deep", "description": "需要推理的任務", "model": "claude-opus-4-1", "provider": "anthropic", "reasoning_effort": "high"},
            ],
            "default": "fast",
        },
        "profile_routes": {
            "profiles": [{"name": "research", "description": "研究代理"}, {"name": "ops", "description": "營運代理"}],
            "default": "research",
        },
        "profiles": ["default", "research", "ops"],
    }


def r_oauth(m, q, body):
    return 200, {
        "providers": [
            {"id": "nous", "name": "Nous", "flow": "device_code", "status": {"logged_in": True, "source": "nous_portal", "source_label": "Nous Portal",
                        "token_preview": "nous_…4f2a", "has_refresh_token": True,
                        "free_tier": False, "account_tier": "Pro"}, "subtitle": "已連結", "sign_in_label": "重新登入", "sign_out_label": "登出", "disconnectable": True, "plan_notice": None, "links": [{"label": "帳號設定", "url": "https://nousresearch.com/account"}]},
            {"id": "anthropic", "name": "Anthropic", "flow": "api_key", "status": "not_connected", "subtitle": "使用 API 金鑰", "cli_command": "hermes auth anthropic", "docs_url": "https://docs.anthropic.com", "sign_in_label": "連結", "disconnectable": False, "links": []},
        ]
    }


def r_oauth_start(m, q, body):
    return 200, {"flow": "device_code", "session_id": "sess-oauth-1", "user_code": "WXYZ-1234", "verification_url": "https://nousresearch.com/device", "expires_in": 600, "poll_interval": 5}


def r_oauth_poll(m, q, body):
    return 200, {"status": "pending", "session_id": "sess-oauth-1"}


def r_provider_validate(m, q, body):
    return 200, {"ok": True, "reachable": True, "message": "端點可用", "models": ["qwen3:32b"], "resolved_base_url": (body or {}).get("base_url") or "http://127.0.0.1:11434"}


def r_model_auxiliary(m, q, body):
    with LOCK:
        tasks = [dict(row) for row in STATE["auxiliary_tasks"]]
    return 200, {
        "main": {"model": STATE["model"]["model"], "provider": STATE["model"]["provider"]},
        "tasks": tasks,
    }


def r_model_catalog(m, q, body):
    return 200, {
        "providers": [
            {
                "slug": "nous",
                "name": "Nous",
                "models": ["hermes-4-70b", "hermes-4-14b"],
                "total_models": 2,
                "is_current": False,
                "source": "catalog",
                "auth_type": "oauth",
                "authenticated": True,
                "free_tier": True,
                "featured_models": ["hermes-4-70b"],
                "plan_usage": {
                    "kind": "subscription",
                    "plan": "Nous Pro",
                    "gauges": [
                        {"label": "本月用量", "left_fraction": 0.62, "style": "normal", "title": "62% 剩餘", "scope": "month"},
                        {"label": "每日上限", "left_fraction": 0.18, "style": "warning", "title": "18% 剩餘", "scope": "day"},
                    ],
                    "paused_reason": None,
                },
            },
            {
                "slug": "anthropic",
                "name": "Anthropic",
                "models": ["claude-sonnet-4-5", "claude-opus-4-1"],
                "total_models": 2,
                "is_current": True,
                "source": "catalog",
                "auth_type": "api_key",
                "authenticated": True,
                "key_env": "ANTHROPIC_API_KEY",
                "plan_usage": None,
            },
        ]
    }


def r_ops(m, q, body):
    name = unquote(m.group("name"))
    return 200, {"name": name, "ok": True, "pid": 4242, "action_id": f"act-{name}", "already_running": False, "archive": None, "error": None}


def r_action_status(m, q, body):
    name = unquote(m.group("name"))
    return 200, {
        "name": name,
        "running": False,
        "exit_code": 0,
        "pid": 4242,
        "lines": [f"[{name}] 開始", f"[{name}] 完成"],
        "receipt": {"ok": True},
    }


def r_update_check(m, q, body):
    return 200, {
        "current_version": "0.23.1",
        "behind": 0,
        "update_available": False,
        "can_apply": True,
        "install_method": "git",
        "update_command": "hermes update",
        "message": "已是最新版本",
        "channel": "stable",
        "branch": "main",
        "source_version": "3b421578",
        "rollback_to": None,
        "held": False,
    }


def r_web_access_start(m, q, body):
    return 200, {"enabled": True, "gateway_state": "serving", "gateway_url": f"http://127.0.0.1:{PORT}", "lan_address": "192.168.1.24", "public_url": None, "port": PORT, "mode": "lan", "nous_signed_in": True, "restart_started": False, "restart_busy": False, "restart_error": None}


def r_web_access_stop(m, q, body):
    return 200, {"enabled": False, "gateway_state": "off", "gateway_url": None, "lan_address": "192.168.1.24", "public_url": None, "port": PORT, "mode": "local", "nous_signed_in": True, "restart_started": False, "restart_busy": False, "restart_error": None}


def r_connectors(m, q, body):
    return 200, {
        "connectors": [
            {"id": "github", "name": "GitHub", "kind": "managed", "category": "開發", "state": "connected", "in_catalog": True, "tool_count": 12, "tools_on": 12, "account": "wai@example.com", "tools": [{"name": "create_issue", "enabled": True}, {"name": "list_prs", "enabled": True}, {"name": "merge_pr", "enabled": False}]},
            {"id": "slack", "name": "Slack", "kind": "managed", "category": "通訊", "state": "available", "in_catalog": True, "tool_count": 8, "tools_on": 0, "account": None, "tools": [{"name": "post_message", "enabled": False}, {"name": "list_channels", "enabled": False}]},
            {"id": "notion", "name": "Notion", "kind": "managed", "category": "文件", "state": "access_expired", "in_catalog": True, "tool_count": 6, "tools_on": 6, "account": "wai@example.com", "tools": [{"name": "search", "enabled": True}, {"name": "create_page", "enabled": True}]},
            {"id": "postgres", "name": "Postgres", "kind": "mcp_custom", "category": "資料", "state": "connected", "in_catalog": False, "tool_count": 2, "tools_on": 2, "account": None, "tools": [{"name": "query", "enabled": True}, {"name": "describe_table", "enabled": True}]},
        ]
    }


def r_plugins(m, q, body):
    return 200, {
        "plugins": [
            {"id": "kanban", "name": "Kanban", "version": "1.4.2", "description": "把對話變成看板卡片", "enabled": True, "source": "bundled", "update_available": False, "tools": ["kanban.run"], "author": "Nous Research"},
            {"id": "radio", "name": "Radio", "version": "0.9.1", "description": "狀態列的電台播放", "enabled": False, "source": "bundled", "update_available": True, "tools": [], "author": "Nous Research"},
            {"id": "hello-runtime", "name": "Hello Runtime", "version": "2.0.0", "description": "在設定裡示範外掛設定頁", "enabled": True, "source": "hub", "update_available": False, "tools": [], "author": "community"},
        ]
    }


def r_inbox(m, q, body):
    rows = []
    for job in STATE["cron_jobs"]:
        if job.get("last_status") in ("success", "failed"):
            rows.append({
                "id": f"inbox-{job['id']}",
                "job_id": job["id"],
                "job_name": job["name"],
                "title": job["name"],
                "preview": job.get("last_error") or "執行完成，沒有需要處理的事項。",
                "status": job.get("last_status"),
                "session_id": f"run-{job['id']}-0",
                "timestamp": job.get("last_run_at"),
                "unread": job.get("last_status") == "failed",
            })
    return 200, {"items": rows, "unread": sum(1 for r in rows if r["unread"])}


def r_inbox_read(m, q, body):
    return ok()


ROUTES = [
    ("GET", r"^/auth/native/authorize$", r_native_authorize),
    ("GET", r"^/login$", r_login_page),
    ("POST", r"^/auth/login$", r_password_login),
    ("POST", r"^/auth/native/token$", r_native_token),
    ("POST", r"^/auth/native/refresh$", r_native_refresh),
    ("POST", r"^/api/auth/ws-ticket$", r_ws_ticket),
    ("GET", r"^/api/status$", r_status),
    ("GET", r"^/api/webapp-access/status$", r_web_access),
    ("POST", r"^/api/webapp-access/restart$", r_web_access_restart),
    ("POST", r"^/api/webapp-access/start$", r_web_access_start),
    ("POST", r"^/api/webapp-access/stop$", r_web_access_stop),
    ("GET", r"^/api/sessions$", r_sessions),
    ("GET", r"^/api/profiles/sessions$", r_profile_sessions),
    ("POST", r"^/api/profiles/sessions/pull-requests$", r_session_pull_requests),
    ("GET", r"^/api/profiles/sessions/sidebar$", r_sidebar),
    ("GET", r"^/api/sessions/search$", r_session_search),
    ("GET", r"^/api/sessions/(?P<id>[^/]+)$", r_session),
    ("GET", r"^/api/sessions/(?P<id>[^/]+)/messages$", r_session_messages),
    ("GET", r"^/api/sessions/(?P<id>[^/]+)/mutation-snapshot$", r_session_mutation_snapshot),
    ("PATCH", r"^/api/sessions/(?P<id>[^/]+)$", r_session_patch),
    ("DELETE", r"^/api/sessions/(?P<id>[^/]+)$", r_session_delete),
    ("GET", r"^/api/model/info$", r_model_info),
    ("GET", r"^/api/model/options$", r_model_options),
    ("POST", r"^/api/model/set$", r_model_set),
    ("GET", r"^/api/model/auxiliary$", r_model_auxiliary),
    ("GET", r"^/api/model/moa$", r_moa_get),
    ("PUT", r"^/api/model/moa$", r_moa_put),
    ("GET", r"^/api/model/recommended-default$", r_recommended_default),
    ("GET", r"^/api/model/catalog$", r_model_catalog),
    ("GET", r"^/api/skills$", r_skills),
    ("GET", r"^/api/skills/content$", r_skill_content),
    ("PUT", r"^/api/skills/toggle$", r_skill_toggle),
    ("GET", r"^/api/tools/toolsets$", r_toolsets),
    ("PUT", r"^/api/tools/toolsets/(?P<name>[^/]+)$", r_toolset_put),
    ("GET", r"^/api/mcp/servers$", r_mcp_servers),
    ("PUT", r"^/api/mcp/servers/(?P<name>[^/]+)/enabled$", r_mcp_enabled),
    ("GET", r"^/api/profiles$", r_profiles),
    ("GET", r"^/api/profiles/(?P<name>[^/]+)/soul$", r_soul_get),
    ("PUT", r"^/api/profiles/(?P<name>[^/]+)/soul$", r_soul_put),
    ("GET", r"^/api/cron/jobs$", r_cron_jobs),
    ("POST", r"^/api/cron/jobs$", r_cron_create),
    ("GET", r"^/api/cron/jobs/(?P<id>[^/]+)$", r_cron_job),
    ("PUT", r"^/api/cron/jobs/(?P<id>[^/]+)$", r_cron_update),
    ("DELETE", r"^/api/cron/jobs/(?P<id>[^/]+)$", r_cron_delete),
    ("GET", r"^/api/cron/jobs/(?P<id>[^/]+)/runs$", r_cron_runs),
    ("POST", r"^/api/cron/jobs/(?P<id>[^/]+)/(?P<action>pause|resume|trigger|cancel)$", r_cron_action),
    ("GET", r"^/api/messaging/platforms$", r_platforms),
    ("GET", r"^/api/webhooks$", r_webhooks),
    ("GET", r"^/api/config$", r_config_get),
    ("PUT", r"^/api/config$", r_config_put),
    ("GET", r"^/api/config/schema$", r_config_schema),
    ("GET", r"^/api/env$", r_env_get),
    ("PUT", r"^/api/env$", r_env_put),
    ("GET", r"^/api/memory$", r_memory),
    ("GET", r"^/api/curator$", r_curator),
    ("GET", r"^/api/logs$", r_logs),
    ("GET", r"^/api/learning/graph$", r_learning_graph),
    ("GET", r"^/api/learning/node$", r_learning_node),
    ("GET", r"^/api/fs/list$", r_fs_list),
    ("GET", r"^/api/fs/read-text$", r_fs_read),
    ("GET", r"^/api/fs/download$", r_fs_download),
    ("GET", r"^/api/fs/read-data-url$", r_fs_read_data_url),
    ("GET", r"^/api/git/review/list$", r_git_review_list),
    ("GET", r"^/api/git/review/diff$", r_git_review_diff),
    ("POST", r"^/api/git/review/pr-list$", r_git_pr_list),
    ("POST", r"^/api/git/review/stage$", r_git_review_action("stage")),
    ("POST", r"^/api/git/review/unstage$", r_git_review_action("unstage")),
    ("POST", r"^/api/git/review/revert$", r_git_review_action("revert")),
    ("GET", r"^/api/git/branches$", r_git_branches),
    ("GET", r"^/api/git/base-branches$", r_git_base_branches),
    ("GET", r"^/api/git/worktrees$", r_git_worktrees),
    ("GET", r"^/api/profiles/projects/tree$", r_profiles_projects_tree),
    ("POST", r"^/api/git/branch/switch$", r_git_branch_switch),
    ("POST", r"^/api/git/worktree/add$", r_git_worktree_add),
    ("POST", r"^/api/git/worktree/remove$", r_git_worktree_remove),
    ("POST", r"^/api/audio/transcribe$", r_transcribe),
    ("POST", r"^/api/audio/speak$", r_speak),
    ("GET", r"^/api/delegation/routing$", r_delegation),
    ("GET", r"^/api/providers/oauth$", r_oauth),
    ("GET", r"^/api/providers/oauth/nous/handoff$", r_nous_handoff),
    ("POST", r"^/api/providers/oauth/(?P<id>[^/]+)/start$", r_oauth_start),
    ("GET", r"^/api/providers/oauth/(?P<id>[^/]+)/poll/(?P<session>[^/]+)$", r_oauth_poll),
    ("POST", r"^/api/providers/validate$", r_provider_validate),
    ("POST", r"^/api/ops/debug-share$", r_debug_share),
    ("POST", r"^/api/ops/(?P<name>[^/]+)$", r_ops),
    ("GET", r"^/api/actions/(?P<name>[^/]+)/status$", r_action_status),
    ("GET", r"^/api/hermes/update/check$", r_update_check),
    ("GET", r"^/api/connectors$", r_connectors),
    ("GET", r"^/api/plugins$", r_plugins),
    ("GET", r"^/api/inbox$", r_inbox),
    ("POST", r"^/api/inbox/read$", r_inbox_read),
    ("GET", r"^/api/analytics/usage$", r_usage),
    ("GET", r"^/api/config/defaults$", r_config_defaults),
    ("GET", r"^/api/cron/blueprints$", r_cron_blueprints),
    ("POST", r"^/api/cron/blueprints/instantiate$", r_cron_blueprint_instantiate),
    ("GET", r"^/api/cron/delivery-targets$", r_cron_delivery_targets),
    ("PUT", r"^/api/curator/paused$", r_curator_paused),
    ("POST", r"^/api/curator/run$", r_curator_run),
    ("PUT", r"^/api/delegation/backend$", r_delegation_backend),
    ("PUT", r"^/api/delegation/backends/model_map$", r_delegation_ok),
    ("PUT", r"^/api/delegation/backends/profile_routes$", r_delegation_ok),
    ("GET", r"^/api/desktop-plugins/root$", r_desktop_plugins_root),
    ("GET", r"^/api/desktop-plugins/list$", r_desktop_plugins_list),
    ("POST", r"^/api/env/reveal$", r_env_reveal),
    ("POST", r"^/api/gateway/restart$", r_gateway_restart),
    ("PUT", r"^/api/memory/provider$", r_memory_provider),
    ("POST", r"^/api/tools/toolsets/(?P<name>[^/]+)/post-setup$", r_toolset_post_setup),
    ("POST", r"^/api/messaging/catalog/(?P<name>[^/]+)/install$", r_messaging_catalog_install),
    ("POST", r"^/api/memory/providers/(?P<name>[^/]+)/oauth/start$", r_memory_provider_oauth_start),
    ("GET", r"^/api/memory/providers/(?P<name>[^/]+)/oauth/status$", r_memory_provider_oauth_status),
    ("GET", r"^/api/memory/providers/(?P<name>[^/]+)/config$", r_memory_provider_config),
    ("PUT", r"^/api/memory/providers/(?P<name>[^/]+)/config$", r_memory_provider_config),
    ("POST", r"^/api/memory/reset$", r_memory_reset),
    ("GET", r"^/api/messaging/platforms/(?P<id>[^/]+)$", r_platform),
    ("PUT", r"^/api/messaging/platforms/(?P<id>[^/]+)$", r_platform),
    ("POST", r"^/api/messaging/platforms/(?P<id>[^/]+)/test$", r_platform_test),
    ("GET", r"^/api/messaging/relay$", r_relay_links),
    ("POST", r"^/api/messaging/relay/(?P<platform>[^/]+)/link$", r_relay_link),
    ("GET", r"^/api/messaging/relay/link/(?P<code>[^/]+)$", r_relay_link_state),
    ("DELETE", r"^/api/messaging/relay/(?P<platform>[^/]+)/accounts/(?P<user>[^/]+)$", r_relay_account_delete),
    ("POST", r"^/api/messaging/telegram/onboarding/start$", r_telegram_onboarding_start),
    ("GET", r"^/api/messaging/telegram/onboarding/(?P<pairing>[^/]+)$", r_telegram_onboarding_status),
    ("POST", r"^/api/messaging/telegram/onboarding/(?P<pairing>[^/]+)/apply$", r_telegram_onboarding_apply),
    ("DELETE", r"^/api/messaging/telegram/onboarding/(?P<pairing>[^/]+)$", r_telegram_onboarding_cancel),
    ("GET", r"^/api/pairing$", r_pairing),
    ("POST", r"^/api/pairing/approve$", r_pairing_ok),
    ("POST", r"^/api/pairing/revoke$", r_pairing_ok),
    ("POST", r"^/api/webhooks/enable$", r_webhook_enable),
    ("POST", r"^/api/webhooks$", r_webhook_create),
    ("DELETE", r"^/api/webhooks/(?P<name>[^/]+)$", r_webhook_delete),
    ("PUT", r"^/api/webhooks/(?P<name>[^/]+)/enabled$", r_webhook_enabled),
    ("GET", r"^/api/providers/custom-endpoints$", r_custom_endpoints),
    ("POST", r"^/api/providers/custom-endpoints$", r_custom_endpoints),
    ("POST", r"^/api/providers/custom-endpoints/validate$", r_custom_endpoint_validate),
    ("POST", r"^/api/providers/custom-endpoints/(?P<id>[^/]+)/activate$", r_delegation_ok),
    ("DELETE", r"^/api/providers/custom-endpoints/(?P<id>[^/]+)$", r_delegation_ok),
    ("POST", r"^/api/providers/oauth/(?P<id>[^/]+)/start$", r_oauth_start),
    ("POST", r"^/api/providers/oauth/(?P<id>[^/]+)/submit$", r_oauth_submit),
    ("GET", r"^/api/providers/oauth/(?P<id>[^/]+)/poll/(?P<session>[^/]+)$", r_oauth_poll),
    ("DELETE", r"^/api/providers/oauth/(?P<id>[^/]+)$", r_delegation_ok),
    ("DELETE", r"^/api/providers/oauth/sessions/(?P<id>[^/]+)$", r_delegation_ok),
    ("GET", r"^/api/tools/terminal/backends$", r_terminal_backends),
    ("PUT", r"^/api/tools/terminal/backend$", r_terminal_backend),
    ("PUT", r"^/api/skills/lock$", r_skill_lock),
    ("GET", r"^/api/skills/hub/updates$", r_skill_hub_updates),
    ("POST", r"^/api/skills/hub/(?P<action>install|uninstall|update)$", r_skill_hub_action),
    ("GET", r"^/api/skills/hub/sources$", r_skill_hub_sources),
    ("GET", r"^/api/skills/hub/search$", r_skill_hub_search),
    ("GET", r"^/api/skills/hub/official$", r_skill_hub_official),
    ("GET", r"^/api/skills/hub/preview$", r_skill_hub_preview),
    ("GET", r"^/api/skills/hub/scan$", r_skill_hub_scan),
    ("POST", r"^/api/profiles/import$", r_profile_import),
    ("POST", r"^/api/profiles/(?P<name>[^/]+)/export$", r_profile_export),
    ("POST", r"^/api/profiles/(?P<name>[^/]+)/export/download$", r_profile_export_download),
    ("GET", r"^/api/profiles/(?P<name>[^/]+)/setup-command$", r_profile_setup_command),
    ("POST", r"^/api/chat/file-upload$", r_chat_file_upload),
    ("POST", r"^/api/mcp/servers/(?P<name>[^/]+)/auth$", r_mcp_oauth_flow),
    ("GET", r"^/api/mcp/oauth/flows/(?P<flow>[^/]+)$", r_mcp_oauth_flow),
    ("POST", r"^/api/mcp/servers/(?P<name>[^/]+)/test$", r_mcp_test),
    ("GET", r"^/api/mcp/servers/(?P<name>[^/]+)/tools$", r_mcp_tools),
    ("PUT", r"^/api/mcp/servers/(?P<name>[^/]+)$", r_mcp_server_update),
    ("DELETE", r"^/api/mcp/servers/(?P<name>[^/]+)$", r_mcp_server_update),
]
COMPILED = [(method, re.compile(pattern), handler) for method, pattern, handler in ROUTES]

# --------------------------------------------------------------------------- websocket

WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
REPLY = (
    "好的，我先把目前的進度整理一下。\n\n"
    "## 已完成\n"
    "- `CronJob` 改成寬鬆解碼\n"
    "- 模型選擇改用 sheet\n\n"
    "```swift\n"
    "let job = try HermesCoding.decoder.decode(CronJob.self, from: data)\n"
    "```\n\n"
    "接下來我會繼續處理其餘畫面。\n\n"
    f"MEDIA:{REPORT_PDF}"
)


def encode_frame(payload, opcode=0x1):
    header = bytes([0x80 | opcode])
    size = len(payload)
    if size < 126:
        header += bytes([size])
    elif size < 65536:
        header += bytes([126]) + struct.pack(">H", size)
    else:
        header += bytes([127]) + struct.pack(">Q", size)
    return header + payload


def read_frame(rfile):
    header = rfile.read(2)
    if len(header) < 2:
        return None
    first, second = header
    opcode = first & 0x0F
    masked = second & 0x80
    size = second & 0x7F
    if size == 126:
        size = struct.unpack(">H", rfile.read(2))[0]
    elif size == 127:
        size = struct.unpack(">Q", rfile.read(8))[0]
    mask = rfile.read(4) if masked else None
    payload = rfile.read(size)
    if mask:
        payload = bytes(byte ^ mask[index % 4] for index, byte in enumerate(payload))
    return opcode, payload


#: The gateway's two ids for a session: the durable key (REST and
#: `session.resume` address it) and the runtime id every session-scoped RPC
#: takes. They are never the same, and an RPC carrying the stored key is
#: refused with 4001 — the mock used to echo whatever the client sent, which is
#: how the app's wrong id survived every test.
LIVE: dict = {}  # runtime id -> stored key


def mint_session(stored=None):
    """A runtime id for `stored`, minting a durable key when there is none."""
    runtime = uuid.uuid4().hex[:8]
    if stored is None:
        stored = datetime.now().strftime("%Y%m%d_%H%M%S_") + uuid.uuid4().hex[:6]
    with LOCK:
        LIVE[runtime] = stored
    return runtime, stored


#: The (revision, generation) each stored session's next write is fenced by.
#: session.resume hands these out and session.mutate checks them, so the pair a
#: client reads and the pair it presents can never drift. Seeded from a row's own
#: counters, or from stable defaults for a session that carries none.
SESSION_FENCES: dict = {}


def session_fence(sid):
    if sid not in SESSION_FENCES:
        row = find_session(sid)
        revision = int(row.get("runtime_revision", 5)) if row else 0
        generation = row.get("runtime_generation") if row else None
        SESSION_FENCES[sid] = [revision, int(generation) if generation is not None else 3]
    return SESSION_FENCES[sid]


#: The reactions each stored session's rows carry: (stored_id, row_id) ->
#: {author: {"emoji", "at"}}. One reaction per author, iOS-Tapback style
#: (persistence/conversation/messages.py set_reaction).
REACTIONS: dict = {}


def reactions_for(sid, row_id):
    """A row's stored reactions, in the shape the gateway serves them."""
    if row_id is None:
        return []
    with LOCK:
        store = REACTIONS.get((sid, row_id)) or {}
        return [{"emoji": v["emoji"], "author": a, "at": v["at"]} for a, v in store.items()]


#: The params each contract-checked method accepts; anything else is refused.
CONTRACT_PARAMS = {
    "client.capabilities": {"server_requests", "desktop_local", "client"},
    "complete.slash": {"text", "session_id", "profile"},
    "session.create": {
        "profile", "request_id", "source", "cwd", "cwd_explicit", "row_cwd", "project_id", "model",
        "provider", "base_url", "api_key", "toolsets", "reasoning", "max_turns", "ignore_rules",
        "yolo", "safe_mode", "ignore_user_config", "skills", "checkpoints", "accept_hooks",
        "pass_session_id", "editor", "title", "hidden", "follow_profile_config", "service_tier",
        "run_budget", "verbose", "client_env", "client", "idempotency_key", "messages",
        "parent_session_id",
    },
    "session.resume": {
        "profile", "session_id", "title", "latest", "workspace", "source", "editor", "api_key",
        "defer_history", "omit_messages", "cols", "display_projection",
    },
    "prompt.submit": {
        "session_id", "text", "display_kind", "interrupted", "queued", "surface", "voice_context",
        "voice_turn", "title_preview", "truncate_before_user_ordinal", "truncate_before_row_id",
        "truncate_before_message_id", "confirm_truncate", "confirm_empty_truncate",
        "confirm_deep_truncate", "rebind_survivor_row_ids",
    },
    # The fenced session write the slash commands go through: one identity, the
    # revision and generation it must find, and the operation's payload.
    "session.mutate": {"session_id", "request_id", "expected_revision", "operation", "payload", "expected_generation"},
    # The model switch the chat picker and /model go through: the gateway
    # dispatches on `key`, and a session-scoped write takes the runtime id.
    "config.set": {"session_id", "key", "value", "scope", "confirm_expensive_model", "profile"},
    # The tapback write: one author's emoji on a row, or a clear.
    "message.react": {"session_id", "row_id", "newest_role", "emoji", "author"},
    "session.interrupt": {"session_id", "expected_hosted_task_id", "resume"},
    "approval.respond": {"session_id", "choice", "all", "request_id", "reason"},
    "clarify.respond": {"session_id", "execution_generation", "prompt_id", "answer"},
    "clarify.lock": {"request_id", "question_id", "answer"},
    "image.attach_bytes": {"session_id", "profile", "content_base64", "data", "filename", "ext"},
    "image.attach": {"session_id", "profile", "path"},
    "image.detach": {"session_id", "profile", "path"},
    "file.attach": {"session_id", "profile", "path", "data_url", "name", "staged_upload"},
    # The subagent RPCs the app calls. The desktop's contract names them
    # exactly: the roster, the transcript tail, the steer and the stop.
    "subagent.list": {"session_id"},
    "session.worktrees": {"session_id"},
    "subagent.tail": {"session_id", "subagent_id"},
    "subagent.steer": {"session_id", "subagent_id", "text"},
    "subagent.interrupt": {"session_id", "subagent_id"},
    # The steer the composer sends into a running turn, and the owner's own
    # usage report: the desktop asks for both through these two RPCs.
    "session.steer": {"session_id", "text", "execution_generation"},
    "slash.exec": {"session_id", "command"},
    # The project list the move-to-project action offers, and the workspace
    # move that re-homes a conversation into a project root.
    "projects.list": {"profile"},
    "session.workspace.move": {"session_key", "cwd", "profile"},
}

#: The extensions the gateway stages an image under; anything else is refused.
IMAGE_EXTENSIONS = frozenset({
    ".png", ".jpg", ".jpeg", ".gif", ".webp",
    ".bmp", ".tiff", ".tif", ".svg", ".ico",
})

#: Images queued on a live session for its next turn, by runtime id.
ATTACHED: dict = {}
#: Files queued on a live session for its next turn, by runtime id.
ATTACHED_FILES: dict = {}

#: The session's workspace: a file inside it is referenced relatively, so the
#: `@file:` ref still resolves when the agent runs from somewhere else.
WORKSPACE = "/Users/you/Documents/hermes_ios"

#: A ref value carrying any of these has to be quoted, or the `@file:` ref does
#: not round-trip back to the path the user picked.
REF_NEEDS_QUOTING = re.compile(r"""[\s()\[\]{}<>"'`]""")


def attachment_ref_path(path):
    """The path as the agent sees it: workspace-relative inside the session's
    workspace, absolute outside it, always with `/` separators."""
    path = os.path.normpath(path)
    prefix = WORKSPACE + os.sep
    if path.startswith(prefix):
        return path[len(prefix):].replace(os.sep, "/")
    return path.replace(os.sep, "/")


def format_ref_value(value):
    """Quote a value that would otherwise break the `@file:` ref."""
    if not value or not REF_NEEDS_QUOTING.search(value):
        return value
    for quote in ("`", '"', "'"):
        if quote not in value:
            return f"{quote}{value}{quote}"
    return value


class SocketSession:
    """One connected client: frame I/O plus the turn it is streaming."""

    def __init__(self, rfile, wfile):
        self.rfile = rfile
        self.wfile = wfile
        self.write_lock = threading.Lock()
        self.answers = {}
        self.answer_events = {}
        self.locked = {}  # clarify request id -> {qid: answer}
        self.clarify_qids = {}  # clarify request id -> the question ids it asked
        self.turn_cancel = threading.Event()
        self.turn_thread = None

    def refuse_unknown_params(self, request_id, method, params):
        """The gateway's contract check. An unknown param is refused with 4000
        before the method runs — that is how `submission_id` was caught."""
        allowed = CONTRACT_PARAMS.get(method)
        for name in params:
            if allowed is not None and name not in allowed:
                self.error(request_id, 4000, (
                    f"invalid params for {method}: {name}: Extra inputs are not permitted — "
                    "the client and the Hermes backend are out of sync (different versions); "
                    "run `hermes update` and restart both"
                ))
                return True
        return False

    def live_session(self, request_id, method, params):
        """The stored key of the live session an RPC addresses, or None after
        refusing it: a session-scoped RPC takes the runtime id, never the key."""
        runtime = params.get("session_id") or ""
        with LOCK:
            stored = LIVE.get(runtime)
        if stored is None:
            sys.stderr.write("WS-IN refused %s: session_id=%r is not a live session\n" % (method, runtime))
            self.error(request_id, 4001, "session not found")
        return stored

    #: The models the mock prices above its default: switching to one comes
    #: back `confirm_required` until a confirmed round-trip, the way the
    #: gateway's expensive-model guard does.
    EXPENSIVE_MODELS = {"claude-opus-5", "gpt-6"}

    def handle_config_set(self, request_id, params):
        """The model switch: `config.set` on the live session, dispatched on
        `key`. Only `model` is wired — the phone writes no other key — and
        anything else gets the gateway's 4002 for an unknown key."""
        key = params.get("key") or ""
        if key != "model":
            self.error(request_id, 4002, "unknown config key: %s" % key)
            return
        # A session-scoped write takes the runtime id, never the stored key —
        # live_session refuses anything else with 4001.
        stored = self.live_session(request_id, "config.set", params)
        if stored is None:
            return
        model, provider = parse_model_switch_value(params.get("value") or "")
        if not model:
            self.error(request_id, 4002, "config.set model requires a model name")
            return
        confirmed = bool(params.get("confirm_expensive_model"))
        busy = bool(self.turn_thread and self.turn_thread.is_alive())
        if busy and not confirmed:
            # The gateway stashes the pick for the NEXT turn start; the
            # answer carries `deferred` and the display model, not the live
            # one (methods_config_set._stash_pending_model_switch).
            with LOCK:
                STATE["pending_model_switch"][stored] = {"model": model, "provider": provider}
            self.result(request_id, {
                "key": key, "value": model, "warning": "", "confirm_required": False,
                "confirm_message": "", "scope": "session", "deferred": True})
            return
        if model in self.EXPENSIVE_MODELS and not confirmed:
            message = "這個模型比目前使用的一般模型昂貴，確定要切換嗎？"
            self.result(request_id, {
                "key": key, "value": model, "warning": message, "confirm_required": True,
                "confirm_message": message, "scope": "session"})
            return
        self.apply_model_switch(stored, model, provider)
        self.result(request_id, {
            "key": key, "value": model, "warning": "", "confirm_required": False,
            "confirm_message": "", "scope": "session"})

    def apply_model_switch(self, stored, model, provider):
        """Land a switch on the session: the lazy row when there is one, the
        create override when the row has not been minted yet."""
        with LOCK:
            row = find_session(stored)
            if row is not None:
                row["model"] = model
                if provider:
                    row["provider"] = provider
            elif model:
                STATE["create_model_overrides"][stored] = [model, provider]

    def send(self, payload):
        data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        with self.write_lock:
            self.wfile.write(encode_frame(data))
            self.wfile.flush()

    def event(self, kind, session_id, payload):
        sys.stderr.write("WS-OUT event=%s\n" % kind)
        self.send({
            "jsonrpc": "2.0",
            "method": "event",
            "params": {
                "type": kind,
                "session_id": session_id,
                "payload": payload,
            },
        })

    def complete(self, session_id, turn_id, text=None, **fields):
        """End the turn the way the gateway does: the assistant row is persisted
        first, then `message.complete` carries the final text and the outcome."""
        stored = LIVE.get(session_id)
        if stored and text:
            with LOCK:
                rows = STATE["messages"].setdefault(stored, [])
                rows.append({
                    "id": f"{stored}-m{len(rows) + 1}",
                    "role": "assistant",
                    "text": text,
                    "timestamp": iso(NOW),
                })
        if stored:
            # The settlement is activity too: the next listing read derives
            # the unread flag against the read watermark.
            with LOCK:
                settled = find_session(stored)
                if settled is not None:
                    settled["last_active"] = now_iso()
        payload = {"turn_id": turn_id, "status": "complete", **fields}
        if text is not None:
            payload["text"] = text
        self.event("message.complete", session_id, payload)

    def result(self, request_id, result):
        self.send({"jsonrpc": "2.0", "id": request_id, "result": result})

    def error(self, request_id, code, message):
        self.send({"jsonrpc": "2.0", "id": request_id, "error": {"code": code, "message": message}})

    # -- turn ------------------------------------------------------------

    def run_turn(self, session_id, text, attached=0, attached_files=0):
        turn_id = f"turn-{uuid.uuid4().hex[:8]}"
        self.turn_cancel.clear()
        try:
            self.event("message.start", session_id, {"turn_id": turn_id})
            # A pick stashed while the session was busy lands at the turn
            # start, the way the gateway does it — the display model the
            # deferred answer promised is the model this turn runs with.
            with LOCK:
                stored_id = LIVE.get(session_id, session_id)
                pending = STATE["pending_model_switch"].pop(stored_id, None)
            if pending:
                self.apply_model_switch(stored_id, pending["model"], pending.get("provider") or "")
            for chunk in ("先看一下目前的狀態，", "再決定下一步。"):
                self.event("reasoning.delta", session_id, {"turn_id": turn_id, "text": chunk})
                time.sleep(0.12)

            if "核准" in text or "approval" in text.lower():
                if not self.ask_approval(session_id, text):
                    return
            if "澄清" in text or "clarify" in text.lower():
                if not self.ask_clarify(session_id, text):
                    return

            if SUBAGENTS:
                self.run_subagents(session_id)

            self.event("tool.generating", session_id, {"name": "read_file"})
            time.sleep(0.1)
            tool_id = f"tool-{uuid.uuid4().hex[:6]}"
            self.event("tool.start", session_id, {
                "tool_id": tool_id, "name": "read_file", "args": {"path": "HermesModels.swift"}})
            self.event("tool.progress", session_id, {"tool_id": tool_id, "message": "讀取 HermesModels.swift", "percent": 0.5})
            time.sleep(0.25)
            # The shape the gateway sends: `result` is the tool's answer, parsed
            # as JSON when it is one, and `summary` is its own one-liner.
            # `result_text` rides only in verbose mode, so a client that reads
            # it alone shows an empty row.
            self.event("tool.complete", session_id, {
                "tool_id": tool_id,
                "name": "read_file",
                "args": {"path": "HermesModels.swift"},
                "result": {
                    "path": "HermesModels.swift",
                    "content": "struct CronJob: Codable, Identifiable, Hashable { … }",
                    "lines": 412,
                },
                "summary": "Read 412 lines from HermesModels.swift",
                "duration_s": 0.31,
            })

            if WHOLE_REPLY:
                # A gateway that does not stream: the reply arrives whole, in
                # the completion. The app has to show it anyway.
                self.complete(session_id, turn_id, text=WHOLE_REPLY_TEXT)
                return

            reply = REPLY
            if attached:
                reply += f"\n\n（已收到 {attached} 張圖片）"
            if attached_files:
                reply += f"\n\n（已附加 {attached_files} 個檔案）"
            words = reply.split(" ")
            for index, word in enumerate(words):
                if self.turn_cancel.is_set():
                    self.complete(session_id, turn_id, status="interrupted", failure_reason="已中斷")
                    return
                self.event("message.delta", session_id, {"turn_id": turn_id, "text": word + (" " if index < len(words) - 1 else ""), "segment": 0})
                time.sleep(0.03)

            if "失敗" in text or "fail" in text.lower():
                # The real sequence for a failed turn: a session-level `error`
                # event, then the completion that explains it. A client that
                # stops listening at the error never shows the reason.
                reason = "模型回應失敗：上游逾時"
                self.event("error", session_id, {"message": reason})
                self.complete(session_id, turn_id, status="error", error=reason,
                              text="The request failed. Your message was not answered.\nDetails: " + reason)
                return

            self.event("session.usage", session_id, {"input_tokens": 1820, "output_tokens": 412, "cost_usd": 0.0113})
            self.complete(session_id, turn_id, text=reply)
        except (OSError, ValueError):
            pass

    def run_subagents(self, session_id):
        """The frames the gateway sends while a subagent works.

        The shape is the gateway's own (`subagent.spawn_requested`,
        `subagent.start`, `subagent.progress`, `subagent.tool`), read by the
        app's subagent channel. The run is also recorded, because the app
        polls `subagent.list` every five seconds and treats the snapshot as
        authoritative for the live runs: a mock that answered with an empty
        roster would erase the very run it just announced.
        """
        run_id = f"sub-{uuid.uuid4().hex[:8]}"
        goal = "唯讀檢查外掛的程式碼，輸出一張缺陷表"
        with LOCK:
            STATE["subagents"][session_id] = [{
                "subagent_id": run_id,
                "goal": goal,
                "status": "running",
                "model": "claude-sonnet-4-5",
                "started_at": NOW.timestamp(),
                "task_count": 1,
                "task_index": 0,
                "tool_count": 3,
                "input_tokens": 1820,
                "output_tokens": 412,
                "files_read": ["docs/inventory/settings.md"],
                "files_written": ["docs/notes.md"],
            }]
        self.event("subagent.spawn_requested", session_id, {
            "subagent_id": run_id,
            "goal": goal,
            "status": "queued",
            "task_count": 1,
            "task_index": 0,
            "started_at": NOW.timestamp(),
        })
        self.event("subagent.start", session_id, {
            "subagent_id": run_id,
            "goal": goal,
            "status": "running",
            "model": "claude-sonnet-4-5",
            "started_at": NOW.timestamp(),
        })
        time.sleep(0.2)
        self.event("subagent.progress", session_id, {
            "subagent_id": run_id,
            "text": "讀取 plugins/advisor 的原始碼",
            "status": "running",
        })
        time.sleep(0.3)
        self.event("subagent.tool", session_id, {
            "subagent_id": run_id,
            "tool_name": "Execute Code",
            "tool_preview": "from hermes_tools import terminal",
            "status": "running",
        })

    def ask_approval(self, session_id, text):
        request_id = f"req-{uuid.uuid4().hex[:8]}"
        params = {
            "session_id": session_id,
            "request_id": request_id,
            "command": "rm -rf /Users/you/Projects/demo/build",
            "description": "代理要刪除 build 目錄",
            "choices": ["once", "session", "always", "deny"],
            "allow_permanent": True,
            "allow_session": True,
            "tool_name": "terminal",
            "kind": "command",
        }
        if "事件" in text:
            params["prompt_id"] = request_id
            params["execution_generation"] = 1
            self.event("approval.request", session_id, params)
        else:
            self.send({"jsonrpc": "2.0", "id": request_id, "method": "approval", "params": params})

        answer = self.wait_for_answer(request_id)
        if answer is None:
            self.complete(session_id, "turn", status="error", failure_reason="核准逾時")
            return False
        choice = (answer.get("result") or {}).get("choice") or answer.get("choice") or "deny"
        if choice == "deny":
            reply = "好的，我不執行這個動作。"
            self.event("message.delta", session_id, {"turn_id": "turn", "text": reply, "segment": 0})
            self.complete(session_id, "turn", text=reply)
            return False
        return True

    def ask_clarify(self, session_id, text):
        request_id = f"req-{uuid.uuid4().hex[:8]}"
        questions = [
            {"qid": "q1", "question": "要部署到哪個環境？", "choices": ["staging", "production"], "multi_select": False},
            {"qid": "q2", "question": "需要先跑測試嗎？", "choices": ["是", "否"], "multi_select": False},
        ]
        params = {"session_id": session_id, "questions": questions}
        if "事件" in text:
            params["prompt_id"] = request_id
            params["execution_generation"] = 1
            self.event("clarify.request", session_id, params)
        else:
            self.send({"jsonrpc": "2.0", "id": request_id, "method": "clarify", "params": params})
        self.clarify_qids[request_id] = [question["qid"] for question in questions]

        answer = self.wait_for_answer(request_id)
        if answer is None:
            self.complete(session_id, "turn", status="error", failure_reason="澄清逾時")
            return False
        return True

    def settle(self, request_id, answer):
        if not request_id:
            return
        self.answers[request_id] = answer
        event = self.answer_events.get(request_id)
        if event:
            event.set()

    def wait_for_answer(self, request_id, timeout=45):
        event = self.answer_events.setdefault(request_id, threading.Event())
        if not event.wait(timeout):
            return None
        return self.answers.pop(request_id, None)

    # -- rpc -------------------------------------------------------------

    def plugins_manage(self, params):
        action = params.get("action") or "list"
        key = params.get("key") or params.get("name") or ""
        if action == "list":
            return {"plugins": PLUGINS, "user_count": 1, "bundled_count": 2, "ok": True}
        if action == "toggle":
            for plugin in PLUGINS:
                if plugin["key"] == key or plugin["name"] == key:
                    plugin["status"] = "enabled" if params.get("enable") else "disabled"
                    return {"ok": True, "plugin": plugin, "restart_required": False, "gateway_reloaded": True}
            return {"ok": False, "error": f"找不到外掛 {key}"}
        if action in ("install", "update"):
            for plugin in PLUGINS:
                if plugin["key"] == key or plugin["name"] == key:
                    plugin["update_available"] = False
                    plugin["version"] = plugin.get("update_target") or plugin.get("version")
                    return {"ok": True, "plugin": plugin, "restart_required": True}
            return {"ok": False, "error": f"找不到外掛 {key}"}
        if action == "remove":
            for plugin in list(PLUGINS):
                if plugin["key"] == key or plugin["name"] == key:
                    PLUGINS.remove(plugin)
                    return {"ok": True, "name": plugin["name"], "restart_required": True}
            return {"ok": False, "error": f"找不到外掛 {key}"}
        if action == "update_all":
            return {"ok": True, "results": [{"name": p["name"], "status": "updated", "detail": None} for p in PLUGINS if p.get("update_available")], "skipped": []}
        if action == "check":
            return {"ok": True, "check_results": [{"name": p["name"], "current": p.get("version"), "latest": p.get("update_target") or p.get("version"), "update_available": bool(p.get("update_available"))} for p in PLUGINS]}
        return {"ok": False, "error": f"mock gateway: unknown plugins.manage action {action}"}

    def handle_message(self, message):
        method = message.get("method")
        request_id = message.get("id")
        params = message.get("params") or {}
        sys.stderr.write("WS-IN method=%s id=%s\n" % (method or "(response)", request_id))

        if method is None and request_id is not None:
            # A response to one of our server requests.
            key = str(request_id)
            self.answers[key] = message
            event = self.answer_events.get(key)
            if event:
                event.set()
            return

        if method in CONTRACT_PARAMS and self.refuse_unknown_params(request_id, method, params):
            return

        if method == "client.capabilities":
            self.result(request_id, {"server_requests": ["approval", "clarify"]})
        elif method == "gateway.ping":
            self.result(request_id, {"ok": True, "ts": iso(NOW)})
        elif method == "complete.slash":
            self.result(request_id, {"items": slash_items(params.get("text") or ""), "replace_from": 1})
        elif method == "session.create":
            # The gateway refuses a cwd that is not an absolute path to a
            # directory that exists (gateway/session_policy.py). The phone has
            # to survive a folder that was deleted, so the mock answers the
            # same way: the create is refused, and the client retries without
            # the cwd.
            cwd = params.get("cwd")
            if isinstance(cwd, str) and cwd:
                if not cwd.startswith("/") or not os.path.isdir(cwd):
                    self.error(request_id, 4001, "invalid_params")
                    return
            # The row is created lazily, on the first prompt — a draft would
            # otherwise leave an empty session behind.
            runtime, stored = mint_session()
            # A client override rides the creation the way the gateway's
            # create_overrides does: the lazy row materializes with it.
            override_model = (params.get("model") or "").strip()
            override_provider = (params.get("provider") or "").strip()
            if override_model:
                with LOCK:
                    STATE["create_model_overrides"][stored] = [override_model, override_provider]
            self.result(request_id, {
                "session_id": runtime,
                "stored_session_id": stored,
                "message_count": 0,
                "messages": [],
                "info": {"model": override_model or "claude-sonnet-4-5", "tools": {}, "skills": {},
                         "cwd": "/Users/you/Documents/hermes_ios", "branch": "main", "lazy": True},
            })
        elif method == "session.resume":
            sid = params.get("session_id") or ""
            with LOCK:
                if sid in LIVE:
                    # A runtime id addresses the session it was minted for.
                    runtime, stored = sid, LIVE[sid]
                else:
                    stored = sid
                    runtime = next((r for r, s in LIVE.items() if s == stored), None)
                    if runtime is None and find_session(stored) is not None:
                        runtime, _ = mint_session(stored)
                rows = STATE["messages"].get(stored, [])
                row = find_session(stored)
            if runtime is None:
                self.error(request_id, 4007, "session not found")
            else:
                fence = session_fence(stored)
                self.result(request_id, {
                    "session_id": runtime,
                    "resumed": stored,
                    "session_key": stored,
                    "message_count": len(rows),
                    "messages": [],
                    "messages_omitted": True,
                    "running": False,
                    "status": "idle",
                    "revision": fence[0],
                    "execution_generation": fence[1],
                    # The session's own model — a pinned session must resume
                    # with the model it runs, not a global default.
                    "info": {"model": (row or {}).get("model") or "claude-sonnet-4-5",
                             "provider": (row or {}).get("provider") or "anthropic",
                             "cwd": "/Users/you/Documents/hermes_ios", "branch": "main"},
                })
        elif method == "projects.list":
            # Every project of the profile (archived included) plus the
            # active one (methods_projects._projects_payload).
            self.result(request_id, {
                "projects": STATE["projects"],
                "active_id": STATE.get("active_project_id"),
            })
        elif method == "session.workspace.move":
            # Re-home a stored session workspace (tui_gateway/methods_session.py
            # session.workspace.move: the stored key and the new cwd).
            key = params.get("session_key") or ""
            cwd = params.get("cwd") or ""
            if not key:
                self.error(request_id, 4007, "session_key required")
                return
            if not cwd:
                self.error(request_id, 4016, "cwd required")
                return
            with LOCK:
                row = find_session(key)
                if row is None:
                    self.error(request_id, 4001, "session not found")
                    return
                row["cwd"] = cwd
                row["git_repo_root"] = cwd
            self.result(request_id, {"session_key": key, "cwd": cwd})
        elif method == "session.mutate":
            sid = params.get("session_id") or ""
            operation = params.get("operation")
            payload = params.get("payload") or {}
            with LOCK:
                if sid in LIVE:
                    runtime, stored = sid, LIVE[sid]
                else:
                    stored = sid
                    runtime = next((r for r, s in LIVE.items() if s == stored), None)
                    if runtime is None and find_session(stored) is not None:
                        runtime, _ = mint_session(stored)
            if runtime is None:
                self.error(request_id, 4007, "session not found")
            elif params.get("request_id") is None or params.get("expected_revision") is None:
                # The gateway refuses an unfenced write outright.
                self.error(request_id, 4009, "mutation_identity_required")
            else:
                fence = session_fence(stored)
                if int(params.get("expected_revision")) != fence[0]:
                    self.error(request_id, 4009, "revision_conflict")
                elif operation != "rename" and (
                    params.get("expected_generation") is None
                    or int(params.get("expected_generation")) != fence[1]
                ):
                    # Only a metadata edit skips the generation fence.
                    self.error(request_id, 4009, "stale_generation")
                else:
                    fence[0] += 1
                    receipt = {"session_id": runtime, "operation": operation, "revision": fence[0], "status": "ok"}
                    if operation == "rewind":
                        receipt["rewound_count"] = 1
                        receipt["target_message"] = {"id": payload.get("target_message_id"), "content": ""}
                    elif operation == "branch":
                        child = "branched-" + uuid.uuid4().hex[:6]
                        receipt["branched_session_id"] = child
                        # The real gateway copies the parent's transcript into
                        # the child (gateway/session_mutations.py), so the child
                        # exists and opens; materialize it here the same way.
                        with LOCK:
                            parent = find_session(stored)
                            parent_rows = STATE["messages"].get(stored, []) or []
                            if parent:
                                child_row = dict(parent)
                                child_row["id"] = child
                                child_row["title"] = (parent.get("title") or "未命名對話") + "（分支）"
                                child_row["parent_session_id"] = stored
                                child_row["message_count"] = len(parent_rows)
                                child_row["archived"] = False
                                child_row["pinned"] = False
                                STATE["sessions"].append(child_row)
                            STATE["messages"][child] = [dict(r) for r in parent_rows]
                            receipt["copied_messages"] = len(parent_rows)
                    elif operation == "rename":
                        receipt["title"] = payload.get("title")
                    self.result(request_id, receipt)
        elif method == "message.react":
            # Set/clear one author's emoji reaction (tapback): one reaction
            # per author, the same emoji again retracts, null clears
            # (tui_gateway/methods_session.py:1216).
            sid = params.get("session_id") or ""
            with LOCK:
                stored = LIVE.get(sid, sid)
            row_id = params.get("row_id")
            newest_role = params.get("newest_role")
            emoji = params.get("emoji")
            author = params.get("author") or "user"
            if row_id is None and newest_role not in ("user", "assistant"):
                self.error(request_id, 4023, "row_id or newest_role required")
            elif emoji is not None and not str(emoji).strip():
                self.error(request_id, 4024, "emoji must be a non-empty string or null")
            elif author not in ("user", "agent"):
                self.error(request_id, 4025, "author must be 'user' or 'agent'")
            else:
                if row_id is None:
                    # A not-yet-persisted message names its role; the newest
                    # live row of that role is the target.
                    rows = STATE["messages"].get(stored, [])
                    matches = [r for r in rows if r.get("role") == newest_role and r.get("id") is not None]
                    row_id = int(matches[-1]["id"]) if matches else None
                if row_id is None:
                    self.error(request_id, 4040, "no message to react to yet")
                else:
                    row_id = int(row_id)
                    emoji = str(emoji).strip() if emoji else None
                    with LOCK:
                        store = REACTIONS.setdefault((stored, row_id), {})
                        existing = store.get(author)
                        if emoji is None:
                            store.pop(author, None)
                        elif existing and existing.get("emoji") == emoji:
                            # Re-tap retracts.
                            store.pop(author, None)
                        else:
                            store[author] = {"emoji": emoji, "at": time.time()}
                        reactions = [{"emoji": v["emoji"], "author": a, "at": v["at"]} for a, v in store.items()]
                    self.result(request_id, {"row_id": row_id, "reactions": reactions})
        elif method == "subagent.tail":
            # The run's own transcript, the way the gateway answers it.
            self.result(request_id, {
                "available": True,
                "text": "讀取 plugins/advisor 的原始碼\n掃描 12 個檔案\n找到 3 個問題",
                "truncated": False,
            })
        elif method == "subagent.steer":
            # A steer is queued, not applied at once.
            self.result(request_id, {"status": "queued"})
        elif method == "session.steer":
            # The steer into a running turn. The gateway refuses one without the
            # execution generation of the turn it corrects
            # (gateway/session_busy_controls.py).
            generation = params.get("execution_generation")
            if not isinstance(generation, int):
                self.error(request_id, 4001, "invalid_params")
                return
            self.result(request_id, {
                "status": "queued",
                "text": params.get("text") or "",
                "execution_generation": generation,
            })
        elif method == "slash.exec":
            # The owner's usage report: the last turn's model, tokens and cost
            # (hermes_cli/gateway_chat_commands.py, the /usage command).
            command = (params.get("command") or "").strip().lower()
            if command != "usage":
                self.error(request_id, 4001, "unknown command")
                return
            stored = self.live_session(request_id, method, params)
            if stored is None:
                return
            with LOCK:
                row = find_session(stored) or {}
            input_tokens = int(row.get("input_tokens") or 0)
            output_tokens = int(row.get("output_tokens") or 0)
            cost = row.get("actual_cost_usd")
            lines = [
                "Last turn:",
                f"  Model: {row.get('model') or 'claude-sonnet-4-5'}",
                f"  Input tokens: {input_tokens:,}",
                f"  Output tokens: {output_tokens:,}",
                f"  Total tokens: {input_tokens + output_tokens:,}",
                f"  API calls: {int(row.get('tool_call_count') or 0):,}",
            ]
            if isinstance(cost, (int, float)):
                lines.append(f"  Cost: ${cost:.4f}")
            self.result(request_id, {"output": "\n".join(lines)})
        elif method == "subagent.interrupt":
            self.result(request_id, {"found": True})
        elif method == "session.worktrees":
            # The branch each run worked in, the way the gateway reports it.
            runtime = params.get("session_id") or ""
            with LOCK:
                roster = list(STATE["subagents"].get(runtime, []))
            self.result(request_id, {
                "worktrees": [
                    {
                        "path": "/Users/you/Documents/hermes_ios",
                        "branch": "feature/subagent-shelf",
                        "repo": "/Users/you/Documents/hermes_ios",
                        "subagent_id": row.get("subagent_id"),
                        "goal": row.get("goal"),
                    }
                    for row in roster
                ],
            })
        elif method == "subagent.list":
            # The roster the app polls as a safety net under the live frames.
            # A session-scoped RPC takes the runtime id, never the stored key:
            # the roster is keyed by the runtime id — the same id the live
            # frames carried — so the poll and the events land in one place.
            runtime = params.get("session_id") or ""
            if not runtime:
                self.error(request_id, 4001, "session not found")
                return
            with LOCK:
                roster = list(STATE["subagents"].get(runtime, []))
            self.result(request_id, {"subagents": roster, "delegations": []})
        elif method == "prompt.submit":
            stored = self.live_session(request_id, method, params)
            if stored is None:
                return
            text = params.get("text") or ""
            # A queued admission waits in the owner's FIFO: it is no user row
            # and starts no turn — the gateway runs it when the turn ends.
            if params.get("queued") is True:
                # The gateway's contract for prompt.submit names four statuses
                # (tui_gateway/contracts/prompt_voice.py:54-82): a running
                # turn queues the row and answers "queued" ALONE — an
                # admission id only when the row was admitted into the OWNER's
                # ledger (tui_gateway/methods_prompt.py:778) — while an idle
                # session runs the prompt at once and answers "streaming"
                # (tui_gateway/methods_prompt.py:1011).
                if self.turn_thread and self.turn_thread.is_alive():
                    with LOCK:
                        STATE["queued_prompts"].setdefault(stored, []).append(text)
                    self.result(request_id, {"status": "queued"})
                    return
                # Idle: fall through to the ordinary submit, which runs it.
            with LOCK:
                if find_session(stored) is None:
                    override = STATE["create_model_overrides"].pop(stored, None)
                    STATE["sessions"].insert(0, make_session(
                        stored, text[:40] or "新對話", text[:120], "/Users/you/Documents/hermes_ios", "main",
                        override[0] if override else "claude-sonnet-4-5",
                        override[1] if override else "anthropic", iso(NOW), is_active=True))
                    STATE["messages"][stored] = []
                rows = STATE["messages"].setdefault(stored, [])
                rows.append({
                    "id": f"{stored}-m{len(rows) + 1}",
                    "role": "user",
                    "text": text,
                    "timestamp": iso(NOW),
                })
                # Activity postdates the read watermark now: the derived
                # unread flag lights the row on the next listing read (the
                # gateway touches activity on every message arrival).
                touched = find_session(stored)
                if touched is not None:
                    touched["last_active"] = now_iso()
            self.result(request_id, {"status": "streaming"})
            # The turn claims whatever was queued on the session, the way the
            # gateway does when a turn starts.
            with LOCK:
                attached = len(ATTACHED.pop(params["session_id"], []))
                attached_files = len(ATTACHED_FILES.pop(params["session_id"], []))
            self.turn_cancel.set()
            if self.turn_thread and self.turn_thread.is_alive():
                self.turn_thread.join(timeout=1)
            self.turn_thread = threading.Thread(
                target=self.run_turn, args=(params["session_id"], text, attached, attached_files),
                daemon=True)
            self.turn_thread.start()
        elif method == "session.interrupt":
            if self.live_session(request_id, method, params) is None:
                return
            self.turn_cancel.set()
            self.result(request_id, {"status": "interrupted"})
        elif method == "prompt.cancel":
            self.turn_cancel.set()
            self.result(request_id, {"ok": True})
        elif method == "image.attach_bytes":
            if self.live_session(request_id, method, params) is None:
                return
            payload = params.get("content_base64") or params.get("data") or ""
            try:
                raw = base64.b64decode("".join(payload.split()), validate=True)
            except Exception:
                return self.error(request_id, 4017, "data is not valid base64")
            if not raw:
                return self.error(request_id, 4017, "image is empty")
            if len(raw) > 25 * 1024 * 1024:
                return self.error(request_id, 4018, f"image too large ({len(raw)} bytes; cap is 25 MB)")
            # The gateway takes the name the client sends before it looks at the
            # bytes, so a mislabelled photo (a HEIC called `.png`) is staged
            # under a name the model cannot open. The app has to transcode; the
            # mock keeps the same rule so a test can see it.
            ext = os.path.splitext(params.get("filename") or "")[1].lower()
            if not ext:
                if raw[:4] == b"RIFF" and raw[8:12] == b"WEBP":
                    ext = ".webp"
                elif raw[:8] == b"\x89PNG\r\n\x1a\n":
                    ext = ".png"
                elif raw[:3] == b"\xff\xd8\xff":
                    ext = ".jpg"
                elif raw[:6] in (b"GIF87a", b"GIF89a"):
                    ext = ".gif"
                elif raw[:2] == b"BM":
                    ext = ".bmp"
                else:
                    ext = ".png"
            if ext not in IMAGE_EXTENSIONS:
                return self.error(request_id, 4016, f"unsupported image extension: {ext}")
            name = f"upload_{uuid.uuid4().hex}{ext}"
            path = f"/tmp/hermes-images/{name}"
            with LOCK:
                ATTACHED.setdefault(params["session_id"], []).append(path)
            self.result(request_id, {
                "attached": True, "path": path, "count": 1, "remainder": "",
                "text": f"[User attached image: {name}]", "bytes": len(raw),
            })
        elif method == "image.detach":
            if self.live_session(request_id, method, params) is None:
                return
            with LOCK:
                queued = ATTACHED.get(params["session_id"], [])
                before = len(queued)
                queued[:] = [path for path in queued if path != params.get("path")]
                count = len(queued)
            self.result(request_id, {"detached": count < before, "count": count})
        elif method == "file.attach":
            if self.live_session(request_id, method, params) is None:
                return
            path = params.get("path")
            if not path:
                return self.error(request_id, 4015, "path or data_url required")
            name = path.rstrip("/").split("/")[-1]
            ref_path = attachment_ref_path(path)
            with LOCK:
                ATTACHED_FILES.setdefault(params["session_id"], []).append(path)
            self.result(request_id, {
                "attached": True, "name": name, "path": path, "ref_path": ref_path,
                "ref_text": f"@file:{format_ref_value(ref_path)}", "uploaded": False,
            })
        elif method == "session.foreign.list":
            self.result(request_id, {
                "conversations": [
                    {"id": "cc-1", "source": "claude", "title": "重構閘道器重連邏輯", "cwd": "/Users/you/Projects/gateway", "excerpt": "重連後要重新取得 execution_generation…", "turn_count": 22, "modified_at": ago(hours=4)},
                    {"id": "cx-1", "source": "codex", "title": "修正 SwiftUI 列表效能", "cwd": "/Users/you/Projects/portal", "excerpt": "LazyVStack 在大量列時的瓶頸…", "turn_count": 9, "modified_at": ago(days=1)},
                ],
                "next_offset": None,
            })
        elif method == "session.foreign.preview":
            self.result(request_id, {
                "messages": [
                    {"role": "user", "content": "重連後 execution_generation 沒有更新。"},
                    {"role": "assistant", "content": "我先看 session.resume 的回應欄位。"},
                ]
            })
        elif method == "session.foreign.import":
            new_id = f"sess-import-{uuid.uuid4().hex[:6]}"
            with LOCK:
                STATE["sessions"].insert(0, make_session(
                    new_id,
                    "重構閘道器重連邏輯（匯入）",
                    "從 Claude Code 匯入的對話。",
                    "/Users/you/Projects/gateway",
                    "main",
                    "claude-sonnet-4-5",
                    "anthropic",
                    iso(NOW),
                    source="import",
                ))
                STATE["messages"][new_id] = transcript_for(new_id)
            self.result(request_id, {"session_id": new_id})
        elif method == "approval.respond":
            self.settle(str(params.get("request_id") or ""), params)
            self.result(request_id, {"resolved": 1})
        elif method == "clarify.respond":
            self.settle(str(params.get("prompt_id") or ""), params)
            self.result(request_id, {"status": "resolved", "prompt_id": params.get("prompt_id")})
        elif method == "clarify.lock":
            # One answer at a time; the last lock resolves the whole request,
            # so a client that never sends the JSON-RPC response still unblocks.
            key = str(params.get("request_id") or "")
            locked = self.locked.setdefault(key, {})
            locked[str(params.get("question_id") or "")] = params.get("answer", "")
            remaining = [qid for qid in self.clarify_qids.get(key, []) if qid not in locked]
            if not remaining:
                self.settle(key, {"answers": dict(locked)})
            self.result(request_id, {"status": "ok", "remaining": remaining})
        elif method == "connectors.list":
            self.result(request_id, {"available": True, "connectors": CONNECTOR_LIST})
        elif method == "connectors.catalog":
            self.result(request_id, {"connectors": CONNECTOR_CATALOG})
        elif method == "connectors.accounts":
            self.result(request_id, {"accounts": CONNECTOR_ACCOUNTS})
        elif method == "connectors.policy.get":
            self.result(request_id, {"layers": [{"kind": "user", "revision": "1", "body": None}]})
        elif method == "connectors.policy.set":
            self.result(request_id, {"ok": True})
        elif method == "connectors.connect":
            self.result(request_id, {"ok": True, "url": "https://connect.example.com/consent/abc", "operation_id": "op-1"})
        elif method in ("connectors.accounts.remove", "connectors.accounts.rename"):
            self.result(request_id, {"ok": True})
        elif method == "connectors.tools":
            slug = params.get("slug") or "github"
            self.result(request_id, {
                "connector": slug,
                "toolkit_version": "2026.11",
                "etag": "etag-1",
                "fetched_at": time.time(),
                "source": "gateway",
                "stale": False,
                "tools": CONNECTOR_TOOLS.get(slug, []),
            })
        elif method == "mcp.servers.status":
            self.result(request_id, {
                "servers": [
                    {"name": "github", "transport": "http", "tools": 3, "connected": True, "disabled": False, "status": "connected", "source": "user", "plugin": None, "needs_auth": False},
                    {"name": "postgres", "transport": "stdio", "tools": 2, "connected": True, "disabled": False, "status": "connected", "source": "user", "plugin": None, "needs_auth": False},
                    {"name": "figma", "transport": "http", "tools": 0, "connected": False, "disabled": True, "status": "disabled", "source": "plugin", "plugin": "design-tools", "needs_auth": True},
                ],
                "checked_at": time.time(),
            })
        elif method == "plugins.manage":
            self.result(request_id, self.plugins_manage(params))
        elif method == "config.set":
            self.handle_config_set(request_id, params)
        else:
            self.error(request_id, -32601, f"mock gateway: unknown method {method}")

    def serve(self):
        self.send({"jsonrpc": "2.0", "method": "event", "params": {"type": "gateway.ready", "payload": {"session_authority": True}}})
        while True:
            frame = read_frame(self.rfile)
            if frame is None:
                return
            opcode, payload = frame
            if opcode == 0x8:
                return
            if opcode == 0x9:
                with self.write_lock:
                    self.wfile.write(encode_frame(payload, opcode=0xA))
                    self.wfile.flush()
                continue
            if opcode not in (0x1, 0x2):
                continue
            try:
                message = json.loads(payload.decode("utf-8"))
            except (UnicodeDecodeError, json.JSONDecodeError):
                continue
            try:
                self.handle_message(message)
            except (BrokenPipeError, ConnectionResetError):
                return


# --------------------------------------------------------------------------- http


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "MockHermesGateway/1.0"

    def log_message(self, fmt, *args):
        if os.environ.get("MOCK_QUIET"):
            return
        sys.stderr.write("%s %s\n" % (self.address_string(), fmt % args))

    def log_request(self, code="-", size="-"):
        """The request line, with the credential it carried.

        Which header a client used is the whole point of the flaky mode: a
        bearer is judged on its own and never falls back to the session-token
        header, so the two are not interchangeable.
        """
        if os.environ.get("MOCK_QUIET"):
            return
        auth = self.headers.get("Authorization") or ""
        token = self.headers.get("X-Hermes-Session-Token") or ""
        credential = "bearer" if auth else ("session-token" if token else "none")
        sys.stderr.write(
            "%s %s %s %s credential=%s\n"
            % (self.address_string(), self.command, self.path, code, credential)
        )


    # -- helpers ---------------------------------------------------------

    def read_body(self):
        length = int(self.headers.get("Content-Length") or 0)
        if not length:
            return None
        raw = self.rfile.read(length)
        try:
            return json.loads(raw.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError):
            return None

    def redirect(self, location):
        self.send_response(302)
        self.send_header("Location", location)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def respond(self, status, payload, content_type="application/json"):
        if isinstance(payload, (bytes, bytearray)):
            data = bytes(payload)
        else:
            data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Last-Modified", "Fri, 04 Dec 2026 06:00:00 GMT")
        self.end_headers()
        self.log_request(status)
        if self.command != "HEAD":
            self.wfile.write(data)

    def dispatch(self):
        global CURRENT_HANDLER
        CURRENT_HANDLER = self

        parsed = urlparse(self.path)
        path = parsed.path
        query = parse_qs(parsed.query)

        if path == "/api/ws" and self.command == "GET":
            if AUTH_ON:
                ticket = (query.get("ticket") or [""])[0]
                if ticket not in TICKETS:
                    return self.respond(401, {"detail": "ticket required"})
                TICKETS.discard(ticket)
            return self.upgrade()

        # A gateway exposed on the network answers `status` publicly and refuses
        # everything else until the caller presents a bearer.
        body = self.read_body() if self.command in ("POST", "PUT", "PATCH", "DELETE") else None
        if (MOCK_DENY_CAPABILITIES and AUTH_ON and path in (
                "/api/skills", "/api/tools/toolsets", "/api/mcp/servers",
                "/api/profiles", "/api/cron/jobs", "/api/messaging/platforms")):
            return self.respond(401, gate_refusal(True))
        if (FLAKY_BEARER and AUTH_ON and path.startswith("/api/")
                and path not in ("/api/status", "/api/auth/ws-ticket")
                and bearer_ok(self) and not FLAGGED_BEARER_OK.get(self.path, False)):
            # Refuse this call once, with the gate's own envelope.
            FLAGGED_BEARER_OK[self.path] = True
            return self.respond(401, gate_refusal(True))
        if AUTH_ON and path.startswith("/api/") and path != "/api/status" and not bearer_ok(self):
            presented = bool(self.headers.get("Authorization"))
            return self.respond(401, gate_refusal(presented))
        if AUTH_ON and path.startswith("/auth/") and path != "/auth/native/token" and path != "/auth/native/refresh":
            pass

        with LOCK:
            for method, pattern, handler in COMPILED:
                if method != self.command:
                    continue
                match = pattern.match(path)
                if match:
                    result = handler(match, query, body)
                    status, payload = result[0], result[1]
                    if isinstance(payload, (bytes, bytearray)):
                        return self.respond(status, payload, result[2] if len(result) > 2 else "text/plain; charset=utf-8")
                    if status in (301, 302, 303, 307) and isinstance(payload, dict) and "Location" in payload:
                        return self.redirect(payload["Location"])
                    return self.respond(status, payload)

        sys.stderr.write("MOCK-MISSING %s %s\n" % (self.command, self.path))
        return self.respond(404, {"detail": f"mock gateway has no fixture for {self.command} {path}"})

    def upgrade(self):
        sys.stderr.write("WS-UPGRADE %s\n" % self.path)
        key = self.headers.get("Sec-WebSocket-Key")
        if not key or "websocket" not in (self.headers.get("Upgrade") or "").lower():
            return self.respond(400, {"detail": "expected a websocket upgrade"})
        accept = base64.b64encode(hashlib.sha1((key + WS_GUID).encode()).digest()).decode()
        protocols = [p.strip() for p in (self.headers.get("Sec-WebSocket-Protocol") or "").split(",") if p.strip()]
        lines = [
            "HTTP/1.1 101 Switching Protocols",
            "Upgrade: websocket",
            "Connection: Upgrade",
            f"Sec-WebSocket-Accept: {accept}",
        ]
        if protocols:
            lines.append(f"Sec-WebSocket-Protocol: {protocols[0]}")
        self.wfile.write(("\r\n".join(lines) + "\r\n\r\n").encode())
        self.wfile.flush()
        self.close_connection = True
        SocketSession(self.rfile, self.wfile).serve()

    do_GET = dispatch
    do_HEAD = dispatch
    do_POST = dispatch
    do_PUT = dispatch
    do_PATCH = dispatch
    do_DELETE = dispatch


def main():
    server = ThreadingHTTPServer((HOST, PORT), Handler)
    server.daemon_threads = True
    sys.stderr.write(f"mock Hermes gateway on http://{HOST}:{PORT}\n")
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
