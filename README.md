<div align="center">

# Hermes for iOS

**The Hermes desktop agent, rebuilt for iPhone and iPad.**

[English](README.md) · [繁體中文](README.zh-Hant.md)

<img src="https://img.shields.io/badge/iOS-17.0%2B-000000?style=for-the-badge&logo=apple&logoColor=white" alt="iOS 17.0+">
<img src="https://img.shields.io/badge/Xcode-27-147EFB?style=for-the-badge&logo=xcode&logoColor=white" alt="Xcode 27">
<img src="https://img.shields.io/badge/Swift-5.9-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 5.9">
<img src="https://img.shields.io/badge/dependencies-0-00F279?style=for-the-badge" alt="No dependencies">
<img src="https://img.shields.io/badge/UI%20tests-39-00C853?style=for-the-badge" alt="39 UI tests">

</div>

A native SwiftUI port of [Hermes desktop](https://github.com/NousResearch/hermes-agent) — the Electron + React agent workspace. Same capabilities, laid out the way an iPhone expects: five tabs, push navigation, sheets instead of floating panels, pull to refresh, swipe actions, long-press menus.

It talks to your own gateway. Point it at a Hermes server you already run — a gateway exposed on the network with a sign-in, a deployment behind a token, or one on the same machine.

<p align="center">
  <img src="docs/screenshots/chat-streamed.png" width="300" alt="Chat with streamed reply, reasoning and tool row">
</p>

<table>
<tr><td><b>Chat that streams</b></td><td>Token-by-token replies with Markdown and fenced code, a collapsible reasoning trail, tool calls with their output and duration — each result folded into the call it answers, a failed result shown as failed — a `/` palette listing the gateway's own commands, and a stop control that ends the turn on the phone and drops the connection. The paperclip's 附加 sheet adds a photo, a camera shot, a file picked from the server's workspace tree, or terminal output pasted as a fenced block; what you pick sits above the input as removable chips and goes to the gateway with the turn. A file the answer delivers gets a card you can download or preview in the app. A new-chat button sits beside the input, and 對話清單 — or a swipe from the left edge — slides out a searchable drawer of past conversations grouped by date. A 命令 button on the toolbar opens a searchable command palette — start a new chat, open a conversation, jump to the common settings pages — and a search field finds messages inside the conversation you are reading. Math renders too: display equations paint with the app's own subset renderer (the desktop uses KaTeX; a phone has no JS engine) and inline math becomes Unicode, so sentences keep flowing.</td></tr>
<tr><td><b>Approvals and clarifications</b></td><td>When the agent needs permission or an answer, a sheet blocks the turn until you choose — once, always, deny with a reason, or answer its questions. The status sheet also carries a per-session YOLO switch — the gateway's own approval-bypass flag for that one conversation.</td></tr>
<tr><td><b>Sign in, don't paste tokens</b></td><td>A gateway exposed on the network uses RFC 8252 native PKCE: the system browser opens its login page, the code comes back to a temporary loopback listener, and tokens land in the Keychain.</td></tr>
<tr><td><b>The workspace, on a phone</b></td><td>Project tree, file previews, a change review with staging and discards, the shell transcript the agent produced, and a library of what recent sessions made.</td></tr>
<tr><td><b>Subagents, the way the desktop shows them</b></td><td>A shelf above the composer counts the runs a turn spawned and lists them: the task, what it is doing now, its state, and a timer that keeps counting. Open a run to steer it, stop it, or read its own transcript.</td></tr>
<tr><td><b>Several gateways, a credential vault</b></td><td>The connection page keeps a device-local list of gateways — add, edit, remove, switch; each connection's API key lives in the Keychain under its own account, and the checkmark always shows which one is live. A credential vault page manages the agent's saved credentials over the gateway's vault RPC: login, payment and address items, plus Bitwarden / 1Password sources with a master-password unlock.</td></tr>
<tr><td><b>Everything else</b></td><td>Skills, toolsets, MCP servers, agents (which you can file under your own sections), connectors, plugins, the skills market, routines with schedules and runs, messaging platforms, webhooks, inbox, memory graph, and a command center.</td></tr>
<tr><td><b>Settings that match the desktop</b></td><td>Connection (with the multi-gateway list), providers, appearance, chat, models with fallbacks, voice, memory, delegation, workspace, browser, safety, sessions (with an archived-conversations page), the credential vault, plugins, billing, advanced, diagnostics, about.</td></tr>
</table>

## Screenshots

| Sessions | Review | Routines |
|---|---|---|
| <img src="docs/screenshots/sessions-list.png" width="240"> | <img src="docs/screenshots/files-review.png" width="240"> | <img src="docs/screenshots/capability-routines.png" width="240"> |

| Skills | Connectors | Models |
|---|---|---|
| <img src="docs/screenshots/capability-skills.png" width="240"> | <img src="docs/screenshots/capability-connectors.png" width="240"> | <img src="docs/screenshots/settings-model.png" width="240"> |

| Terminal transcript | Library | Diagnostics |
|---|---|---|
| <img src="docs/screenshots/files-terminal.png" width="240"> | <img src="docs/screenshots/files-library.png" width="240"> | <img src="docs/screenshots/settings-diagnostics.png" width="240"> |

## Requirements

- Xcode 27 or newer (built with 27.2)
- iOS 17.0 or newer
- No Swift Package, no CocoaPods — the whole app is one target plus a UI test target

## Quick start

```bash
git clone https://github.com/HTTP404Not-Found/hermes_desktop_ios.git
cd hermes_desktop_ios

# Build for the simulator; prints only errors and the result
DEVICE="iPhone 17" sh scripts/build.sh

open HermesIOS.xcodeproj
```

The first screen asks for a server. See [Connecting](#connecting).

## Connecting

### A gateway on the network (sign-in)

```
https://your-host.example.com
```

When `/api/status` answers `auth_required: true`, the app offers **Sign in** instead of a token field. It opens the gateway's own login page in the system auth sheet; when you finish, the app comes back signed in and stays that way.

That is the gateway's native PKCE flow (RFC 8252), implemented end to end:

1. The app generates a `code_verifier`, derives an `S256` challenge, and starts a temporary HTTP listener on `127.0.0.1`.
2. It opens `GET {base}/auth/native/authorize?provider=basic&code_challenge=…&code_challenge_method=S256&redirect_uri=http://127.0.0.1:<port>/callback&state=…`.
3. You sign in on the gateway's page; it redirects a single-use code back to the local listener.
4. `POST /auth/native/token {code, code_verifier}` returns `access_token` and `refresh_token`, stored in the Keychain.
5. REST calls carry `Authorization: Bearer`. A WebSocket upgrade cannot carry headers, so the app mints a 30-second ticket with `POST /api/auth/ws-ticket` and connects with `?ticket=`.

> The gateway only accepts **loopback** redirects (`http://127.0.0.1:port/…`) and rejects custom schemes — that is why the temporary listener exists.

iOS asks once before handing a host to the browser ("… wants to use 127.0.0.1 to sign in"). Allow it; the sheet opens the real login page.

### A gateway with a deployment token

Enter the address and the token. The token is sent as `Authorization: Bearer` and `X-Hermes-Session-Token` (the header names the gateway actually reads — not `X-Api-Key`).

### A gateway on the same machine

`hermes desktop` and `hermes gateway run` bind `127.0.0.1` only, and their scoped endpoints demand a one-time native ticket minted over `~/.hermes/gateway.sock` — a phone cannot produce it. On a simulator pointed at `http://127.0.0.1:<port>` you will see `/api/status` succeed and everything else answer 401. To use a phone, turn on **Web Access** in the desktop (`webapp.host: 0.0.0.0`) and sign in, or use a deployment token.

## Verification

`scripts/mock-gateway.py` is a stand-in gateway whose payloads mirror `hermes_cli/web_routers/*` and `apps/shared/src/gateway-contract.generated.ts`. Its state is real: toggles, renames and deletes survive a refresh. Unknown paths answer 404 and are logged, which is how missing fixtures surface.

It also keeps the real gateway's rules: a session has two ids (the stored key REST and `session.resume` address, and the runtime id `session.create` / `session.resume` hand back for session-scoped RPCs), and the wrong one is refused with 4001; a param the contract does not have is refused with 4000. The mock used to echo whatever id the app sent, which is why the app's wrong id never showed up in a test. Tool rows are served in the gateway's real wire shape, alongside a `MEDIA:` PDF, `/api/fs/read-data-url`, and the attachment RPCs with the gateway's strict parameter checks.

```bash
python3 scripts/mock-gateway.py                                  # 127.0.0.1:8787
MOCK_AUTH=1 MOCK_PORT=8799 python3 scripts/mock-gateway.py       # the sign-in variant
MOCK_AUTH=1 MOCK_FLAKY_BEARER=1 MOCK_SIGNED_IN_TOKEN=t MOCK_PORT=8798 \
  python3 scripts/mock-gateway.py                              # refuses one call, then renews
MOCK_WHOLE_REPLY=1 MOCK_PORT=8796 python3 scripts/mock-gateway.py  # no streaming: the reply arrives whole

scripts/verify-ui.sh                                             # restarts the mock gateways every run; UI tests + screenshots
DEVICE="iPad mini (A20 Pro)" OUT=/tmp/ipad-shots scripts/verify-ui.sh
```

`HermesIOSUITests` launches the app, drives it against the mock, and checks the things that break silently: a streamed reply that actually renders, a tool row that shows what the tool produced, tool results in a reopened conversation that read as tools rather than raw JSON, an image and a file that really reach the gateway, an attachment sheet that opens the photo picker, a history drawer that opens and switches conversations, an approval and a clarify whose answer really lets the turn continue, an old conversation that takes a new turn, the way back to a new conversation, agent sections (create, assign, collapse), session detail, every tab, and all four workspace sections. The mock also reacts to prompts — send `核准` for an approval, `澄清` for questions, `失敗` to end a turn with an error.

### Against a real backend

The mock answers the way the app *wants* the payloads, which is exactly how real
defects survived: a bool where the gateway sends `0`/`1`, a string where it
sends an object, a chat id where it sends a record. So the app is also driven
against a real `hermes` backend:

```bash
# 1. an isolated official gateway (no config, no credentials)
HERMES_HOME=/tmp/hermes-shape-home \
  HERMES_DASHBOARD_SESSION_TOKEN=audit-token-123 \
  hermes dashboard --port 8899 --host 127.0.0.1 --skip-build --no-open &

# 2. real sessions and messages to read (the message id is an integer)
python3 scripts/seed-sandbox.py

# 3. compare every declared model against what the server actually answers
python3 scripts/audit-models.py          # 31 endpoints, 0 mismatches

# 4. every endpoint the app calls, with the real status codes
sh scripts/probe-live.sh

# 4b. every write endpoint's request body (this is how a missing required
#     field like `scope` shows up)
python3 scripts/audit-writes.py

# 4c. one real turn: the two session ids, what prompt.submit accepts and
#     refuses, and the order of the events
python3 scripts/probe-turn.py

# 5. the app itself, on 22 screens, against that backend
xcodebuild test -project HermesIOS.xcodeproj -scheme HermesIOS \
  -destination "platform=iOS Simulator,name=iPhone 17" \
  -derivedDataPath /tmp/hermes-ui-dd \
  -resultBundlePath /tmp/hermes-live.xcresult \
  -only-testing:HermesIOSUITests/HermesIOSUITests/testLiveServerCapabilities

# 6. the app itself, one turn against that backend
xcodebuild test -project HermesIOS.xcodeproj -scheme HermesIOS \
  -destination "platform=iOS Simulator,name=iPhone 17" \
  -derivedDataPath /tmp/hermes-ui-dd \
  -only-testing:HermesIOSUITests/HermesIOSUITests/testLiveServerTurn
```

`scripts/probe-proxy.py` records the headers the app actually sends and
forwards them to the real backend unchanged — it is how "the app sent a
credential and the server ignored it" became visible. `scripts/probe-turn.py`
sends one turn to the real gateway and prints the two ids `session.create` /
`session.resume` answer with, the params `prompt.submit` accepts and refuses,
and the events that follow — it is how the app's every turn being refused on a
device was confirmed.

Current status: the app builds clean, the UI suite holds 39 tests — run them
with scripts/verify-ui.sh against the mock (it needs a simulator runtime;
2 opt-in tests are skipped by default), and the real-backend tests were last run
across 22 screens and one real turn.
The iPad layout
was checked the same way. The browser sign-in is verified against the mock with
a scripted flow (authorize → login → code → token → bearer call → socket
ticket, including a rejected replay); the last leg — typing into the system
auth sheet — is not automatable, so the UI test stops at "the login page opened"
and is opt-in.

## Packaging an IPA

```bash
sh scripts/build-ipa.sh                                    # uses the team Xcode already knows
TEAM=ABCDE12345 BUNDLE_ID=com.you.hermesios sh scripts/build-ipa.sh
```

With a signing identity it archives and exports an installable IPA. Without one it still produces an unsigned IPA (`build/HermesIOS-unsigned.ipa`) that has to be re-signed with your own Apple ID through Xcode, Sideloadly or AltStore — iOS refuses to install an unsigned app. A free Apple ID works, but the app then expires after seven days.

The latest unsigned IPA is attached to [GitHub Releases](https://github.com/HTTP404Not-Found/hermes_desktop_ios/releases/latest); what each version fixed is in `docs/RELEASE_NOTES.md`.

## Project structure

```
HermesIOS/
  App/            entry point, root view, tab shell, connect and sign-in screen
  Core/
    Auth/         PKCE, loopback callback server, session and tokens
    Models/       every payload type (lenient decoding: microsecond timestamps,
                  nullable fields, snake_case and camelCase, ...ID keys)
    Networking/   HermesClient (REST actor) and HermesGatewaySocket (JSON-RPC over WebSocket)
    State/        HermesStore: connection, data, chat streaming, approvals and clarifications
    Storage/      AppSettings (preferences) and Keychain (tokens)
    Voice/        dictation
  DesignSystem/   palette, type, spacing, reusable components (the Portal look)
  Features/       Chat / Sessions / Files / Capabilities / Automation / Settings / Preview
HermesIOSUITests/ end-to-end tests
scripts/          build.sh, build-ipa.sh, mock-gateway.py, verify-ui.sh,
                 audit-models.py, audit-writes.py, probe-live.sh,
                 probe-proxy.py, probe-turn.py, seed-sandbox.py
docs/             desktop inventories, the port contract, screenshots
```

## Troubleshooting

| Symptom | Cause |
|---|---|
| Connected, but every list is empty | A loopback gateway answered `/api/status` and 401'd the rest. Use Web Access or a token. |
| Sign-in sheet never opens | The consent dialog above the app was dismissed. Tap Sign in again and allow it. |
| Installed the IPA and nothing happens | The IPA was unsigned. Re-sign it with your Apple ID. |
| App stops working after a week | Free provisioning expired. Rebuild and reinstall. |
| Skills market is empty | The catalogue is a ~68 MB JSON fetched from GitHub Pages and is not paged yet; it can take a while or fail on a slow link. |

## Limitations

- Sign-in supports the `basic` (username and password) provider. A deployment offering only an OAuth provider stops at its login page.
- The skills catalogue is one large JSON (`skills.json`, ~68 MB) without paging or streaming.
- The terminal tab is a read-only transcript: a phone cannot host a PTY.
- The library scans the eight most recent sessions on device; the desktop scans thirty.
- Desktop-only surfaces are not ported: floating HUD, pets, keyboard shortcuts, the Quick Entry mini window.
## License

Released under the [PolyForm Noncommercial License 1.0.0](LICENSE). Noncommercial use, modification and distribution are permitted; commercial use requires separate permission from the author.

## Acknowledgements

Interface and feature spec come from [`NousResearch/hermes-agent`](https://github.com/NousResearch/hermes-agent), specifically `apps/desktop`. This is an independent iOS port, not an official release.
