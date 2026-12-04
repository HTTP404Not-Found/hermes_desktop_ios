# Hermes Desktop — Backend Transport Inventory (for iOS port)

Source: `/Users/you/Documents/hermes_ios/.reference/hermes-agent`
Desktop app root: `apps/desktop`. Shared client: `apps/shared`. Backend (Python): `gateway/`, `tui_gateway/`, `hermes_cli/`.

Every path below is relative to `apps/desktop/` unless prefixed with `apps/shared/` or a backend root
(`gateway/`, `hermes_cli/`, `tui_gateway/`).

The phone cannot spawn the local Python backend. It must reach a running gateway over the network.
This file is the contract that decides how the iOS networking layer is written.

---

## REST base URL

### Gateway origin (canonical local gateway)
- desktop files: `electron/local-gateway.ts` (`ensureLocalGateway`, `assertLocalGatewayEndpoint`), `electron/backend-api-url.ts` (`joinBackendApiUrl`), `electron/backend-discovery.ts` (`parseSpawnLedger`), `electron/backend-health.ts` (`waitForHermesReady`)
- purpose: The base URL is never configured — it is *discovered* from the running gateway's own descriptor.
- shows (the derivation, verbatim):
  ```ts
  // electron/local-gateway.ts:255
  return { baseUrl: endpoint.api_origin,
           wsUrl: `${endpoint.api_origin.replace(/^http/, 'ws')}/api/ws?native_dial=unminted`,
           mode: 'local', source: 'local', authMode: 'native', token: '',
           gatewayEndpoint: endpoint }
  ```
  `endpoint.api_origin` comes from `hermes gateway ensure --json` → `endpoint.api_origin` (field of `GatewayEndpoint`: `profile_id`, `instance_id`, `authority_epoch`, `runtime_protocol`, `api_origin`, `capabilities`, `supervisor`, `control_home`, `code_sha`).
- the shape is *validated*, not trusted:
  ```ts
  // electron/local-gateway.ts:172-182
  function assertLocalGatewayEndpoint(endpoint: GatewayEndpoint): void {
    const origin = new URL(endpoint.api_origin)
    if (!['http:', 'https:'].includes(origin.protocol) || !['127.0.0.1', '[::1]'].includes(origin.hostname)
        || origin.username || origin.password || origin.pathname !== '/' || origin.search || origin.hash
        || !origin.port || endpoint.runtime_protocol !== 1 || !endpoint.instance_id || !endpoint.profile_id
        || !endpoint.capabilities.includes('session-authority-v1')) {
      throw new Error('Invalid local gateway endpoint')
    }
  }
  ```
- **Answers to Q1:**
  - **Plain http origin**, no TLS, no path prefix (`pathname !== '/'` is refused), no query, no userinfo. `https` is *permitted* by the assertion but the local gateway never produces it.
  - **Default port: none — ephemeral.** The canonical gateway binds `port=0`:
    ```python
    # gateway/run_api.py:265
    async def start_gateway_api(runner, *, host: str = "127.0.0.1", port: int = 0, webapp=None) -> GatewayAPIHandle:
    ```
    The bound port is read back and folded into the origin: `api_origin=dial_origin(listener.getsockname()[0], state.bound_port)` (`gateway/run_api.py:360`).
    The **CLI** default is a fixed port: `hermes dashboard` / `hermes serve` → `--port 9119` (`hermes_cli/subcommands/dashboard.py:18`, `"--port", type=int, default=9119, help="Port (default 9119, 0 for auto-assign by OS)"`).
  - **Path prefix: `/api/`.** Every REST path the desktop calls starts with `/api/` (e.g. `/api/status`, `/api/health`, `/api/sessions`, `/api/config`, `/api/skills`, `/api/model/options`, `/api/profiles`, `/api/cron/jobs`, `/api/mcp/servers`, `/api/env`, `/api/logs`, `/api/webapp-access/status` — enumerated in `src/api/*.ts`).
  - `joinBackendApiUrl` (`electron/backend-api-url.ts`) is the only sanctioned joiner and refuses anything that could retarget the host:
    ```ts
    if (!path.startsWith('/') || path.startsWith('//')) {
      throw new Error('Hermes API path must be a relative path starting with a single "/".')
    }
    ...
    if (joined.origin !== base.origin) { throw new Error('Hermes API path must not change the backend origin.') }
    ```
  - **Profile scoping:** every lifecycle/status/settings REST call carries `?profile=<name>` (`electron/connection-config.ts` → `pathWithProfileScope`); session reads take `?profile=` or `body.profile`.
- data: `src/api/client.ts` (`hermesApi`, `connectionScoped`, `profileScoped`), `src/api/sessions.ts`, `src/api/config.ts`, `src/api/models.ts`, `src/api/profiles.ts`, `src/api/cron.ts`, `src/api/skills.ts`, `src/api/toolsets.ts`, `src/api/mcp.ts`, `src/api/system.ts`, `src/api/webapp-access.ts`.
- **ios note:** `HermesClient.baseURL` must be the gateway's *origin* (scheme+host+port, no path); build every request as `baseURL + "/api/..." + "?profile=..."`. Never hardcode 9119 — the canonical gateway's port is ephemeral and is reported by `GET /api/webapp-access/status` (`lan_address`, `port`) or by the Web Access pane.

### Loopback-only origin (BLOCKER for a phone)
- desktop files: `gateway/webapp_listener.py` (`dial_origin`, `dial_host`, `loopback_companion`), `gateway/run_api.py` (`start_gateway_api`)
- purpose: Even when the listener binds a specific non-loopback address, the *advertised* origin is a loopback address.
- shows:
  ```python
  # gateway/webapp_listener.py
  def dial_host(bind_host: str) -> str:
      if _is_loopback(bind_host): return bind_host
      return loopback_companion(bind_host) or ("::1" if bind_host == "::" else "127.0.0.1")
  def dial_origin(bind_host: str, port: int) -> str:
      host = dial_host(bind_host)
      return f"http://[{host}]:{port}" if ":" in host else f"http://{host}:{port}"
  ```
- actions: none for the phone — this is the reason a phone cannot use the local gateway's advertised origin.
- data: `hermes gateway ensure --json` (`electron/local-gateway.ts`), `~/.hermes/spawn-ledger.json` (`electron/backend-discovery.ts`).
- **ios note:** the iOS app must NEVER assume `127.0.0.1`. It must use an explicitly entered LAN address (or the `lan_address` the Web Access status reports). The desktop's `api_origin` path is unusable from a phone.

---

## WebSocket

### WebSocket URL and credential shapes
- desktop files: `electron/connection-config.ts` (`buildGatewayWsUrl`, `buildGatewayWsUrlWithTicket`, `resolveTestWsUrl`, `authModeFromStatus`), `electron/local-gateway.ts` (`createLocalGatewayDials`), `src/api/canonical-protocol.ts` (`openGatewaySocket`, `CANONICAL_GATEWAY_PROTOCOL`)
- purpose: The RPC/streaming socket. Path is always `/api/ws` beside the REST origin; the credential differs per auth model.
- shows — three distinct URL shapes:
  1. **Local / native (Desktop on the same machine):**
     ```ts
     // electron/local-gateway.ts:355
     prepare(origin, ticket, webContentsId) {
       return `${reserve(new URL(`${origin.replace(/^http/, 'ws')}/api/ws`), ticket, webContentsId, false)}&ticket=${encodeURIComponent(ticket)}`
     }
     ```
     The renderer then strips the query ticket and moves it into a **subprotocol**:
     ```ts
     // src/api/canonical-protocol.ts:12-22
     export function openGatewaySocket(url: string): WebSocket {
       const parsed = new URL(url)
       if (!parsed.searchParams.has('native_dial')) { return new WebSocket(url) }
       const ticket = parsed.searchParams.get('ticket')
       if (!ticket) { throw new Error('Native gateway requires a fresh private ticket') }
       parsed.searchParams.delete('ticket')
       return new WebSocket(parsed.toString(), [CANONICAL_GATEWAY_PROTOCOL, `hermes-gateway-ticket.${ticket}`])
     }
     ```
     `CANONICAL_GATEWAY_PROTOCOL = 'hermes-gateway-v1'`. `?native_dial=<uuid>` is an Electron-internal marker that says "this socket has a one-use ticket"; it is **not** sent to the server as auth.
  2. **Remote, token mode:**
     ```ts
     // electron/connection-config.ts:99-105
     function buildGatewayWsUrl(baseUrl, token) {
       const parsed = new URL(baseUrl)
       const wsScheme = parsed.protocol === 'https:' ? 'wss' : 'ws'
       const prefix = parsed.pathname.replace(/\/+$/, '')
       return `${wsScheme}://${parsed.host}${prefix}/api/ws?token=${encodeURIComponent(token)}`
     }
     ```
  3. **Remote, OAuth mode:** `ws(s)://host[:port][/prefix]/api/ws?ticket=<ticket>` (`buildGatewayWsUrlWithTicket`, same file:107-113). The ticket is single-use with a **30 s TTL** and must be re-minted before *every* connect.
- actions: the client sends `client.capabilities` on the first `gateway.ready` (see the handshake below), then a JSON-RPC `gateway.ping` every 15 s.
- data: `src/api/client.ts` (`HermesGateway.connect`), `apps/shared/src/json-rpc-gateway.ts` (`JsonRpcGatewayClient.connect`), `apps/shared/src/json-rpc-channel.ts`.
- **ios note:** `HermesGatewaySocket.connect()` already builds `{baseURL}/api/ws` — it must be changed to carry one of the three credential shapes above. Do **not** send `Authorization: Bearer` on the WS upgrade: the gateway reads the credential from the **query string** (`?token=`, `?ticket=`) or the `Sec-WebSocket-Protocol` header, never from `Authorization`.

### Subprotocol / ticket handshake
- desktop files: `src/api/canonical-protocol.ts` (`openGatewaySocket`), `hermes_cli/web_server_boundary.py` (`_gateway_ws_ticket_from_subprotocol`), `hermes_cli/web_server_chat.py` (`_ws_auth_reason`, `_consume_ws_ticket`), `gateway/run_api.py` (the `/api/ws` admission middleware)
- purpose: The gateway accepts **exactly two** subprotocol forms, and one of them only from a loopback peer.
- shows:
  ```python
  # hermes_cli/web_server_boundary.py:182-197
  _GATEWAY_WS_PROTOCOL = "hermes-gateway-v1"
  _GATEWAY_WS_TICKET_PROTOCOL_PREFIX = "hermes-gateway-ticket."

  def _gateway_ws_ticket_from_subprotocol(ws) -> tuple[str, str]:
      raw = str(ws.headers.get("sec-websocket-protocol", "") or "")
      protocols = [value.strip() for value in raw.split(",") if value.strip()]
      ticket_protocols = [value for value in protocols if value.startswith(_GATEWAY_WS_TICKET_PROTOCOL_PREFIX)]
      if not ticket_protocols: return "", "none"
      if _GATEWAY_WS_PROTOCOL not in protocols or len(ticket_protocols) != 1: return "", "invalid"
      ticket = ticket_protocols[0][len(_GATEWAY_WS_TICKET_PROTOCOL_PREFIX):]
      return (ticket, "ok") if ticket else ("", "invalid")
  ```
  The server-side admission (`gateway/run_api.py:545-566`):
  ```python
  ticket, reason = _gateway_ws_ticket_from_subprotocol(ws)
  # Native grants are loopback-only, so a remote ticket is the Webapp's (the mobile app sends no
  # Origin, #147361). Origin is client-controlled, so this reaches no gate an Origin could not.
  native_peer = bool(ws.client) and ws.client.host in {'127.0.0.1', '::1'}
  if reason == 'none' or ws.headers.get('origin') or (reason == 'ok' and not native_peer):
      ... return await self.app(scope, receive, send)      # fall through to the normal handler
  if (reason != 'ok' or not _embedded_chat_enabled()
          or ws_host_origin_reason(ws, state) is not None or ws_client_reason(ws, state) is not None
          or ws.headers.get('origin') or not native_peer):
      await ws.close(code=4403)
      return
  ... grant = self.runner.session_ticket_store.redeem(ticket, profile_id=None, purpose='interactive')
  ```
- actions:
  - Send `Sec-WebSocket-Protocol: hermes-gateway-v1` always (the server selects and reflects only `hermes-gateway-v1`).
  - Add `hermes-gateway-ticket.<ticket>` **only** for the local native grant.
  - The native grant is minted over a **unix control socket**, not HTTP:
    ```ts
    // electron/local-gateway.ts:665
    socket.on('connect', () => socket.write(JSON.stringify({ protocol: 1, id: 1, verb: 'session-ticket',
      params: { profile_id: home, instance_id: endpoint.instance_id, purpose, ...ticketScope(purpose) } }) + '\n'))
    ```
    `purpose` ∈ `interactive` (WS) | `native-http` (REST) | `native-profile-create` | `native-profile-registry`; `scope:'host'` for `interactive` (one host-scoped grant for every served profile).
- data: `electron/local-gateway.ts` (`mintLocalGatewayTicket`, `ticketScope`, `nativeGrantPurpose`), `hermes_cli/dashboard_auth/ws_tickets.py` (browser ticket store), `gateway/session_ticket_store` (native store).
- **ios note:** the native ticket path is **unusable from a phone** — it needs the local unix socket *and* a loopback peer. A phone must use `?ticket=` (from `POST /api/auth/ws-ticket`) or `?token=`. Also: `Sec-WebSocket-Protocol` with a comma-separated list is what the gateway parses, so send exactly `hermes-gateway-v1` (and optionally the ticket form).

### Frame envelope (verbatim shapes)
- desktop files: `apps/shared/src/json-rpc-channel.ts` (`request`, `handleFrame`, `deliverRequest`, `startHeartbeat`), `apps/shared/src/gateway-events.ts` (`GatewayEvent` envelope), `apps/shared/src/gateway-contract.generated.ts` (`JsonRpcFrame`, `GatewayEventMap`)
- purpose: One JSON-RPC 2.0 object per WebSocket **text** message; `jsonrpc` is the only constant.
- shows:
  - **Client → server, request** (`json-rpc-channel.ts:384`):
    ```json
    {"jsonrpc":"2.0","id":1,"method":"session.resume","params":{"session_id":"sess-3","profile":"default"}}
    ```
    `id` is an incrementing **number** for the desktop client (`createRequestId: nextId => nextId` in `src/api/client.ts:789`).
  - **Server → client, response** (`settleResponse`): `{"jsonrpc":"2.0","id":1,"result":{...}}`
    or an error: `{"jsonrpc":"2.0","id":1,"error":{"code":-32601,"message":"...","data":{"reason":"revision_conflict"}}}`
    (error codes seen: `-32601` method not found, `-32603` internal error, `4404` session-not-shown, plus gateway-specific `4000`/`4009`/`4094`.)
  - **Server → client, event notification** (`handleFrame`, `json-rpc-channel.ts:577`): the method is literally `"event"` and the payload is the event envelope.
    ```json
    {"jsonrpc":"2.0","method":"event","params":{"type":"message.delta","session_id":"sess-3","payload":{"text":"Hello","turn_id":"t-1","segment":1,"offset":5},"seq":412,"profile":"default","execution_generation":7,"admission_id":"adm-9","replay_epoch":"ep-1"}}
    ```
    The envelope (`apps/shared/src/gateway-events.ts`): `{type, session_id?, profile?, payload?, seq?, replay_epoch?, replayEpoch?, authority_epoch?, execution_generation?, admission_id?, connectionId?, replayed?}`.
  - **Server → client, request** (`deliverRequest`): `{"jsonrpc":"2.0","id":"srv-17","method":"approval","params":{"session_id":"sess-3","prompt_id":"p-2","choices":["always","once"]}}`
    answered by `{"jsonrpc":"2.0","id":"srv-17","result":{"ok":true}}` or `{"jsonrpc":"2.0","id":"srv-17","error":{"code":-32601,"message":"no handler for server request: approval"}}`.
    Note the id is a **string** here, unlike client requests.
  - **Heartbeat** (`startHeartbeat`): `{"jsonrpc":"2.0","id":"heartbeat-1","method":"gateway.ping","params":{}}` every `DEFAULT_HEARTBEAT_INTERVAL_MS = 15_000`; the transport is dropped after `DEFAULT_HEARTBEAT_DEADLINE_MS = 45_000` of silence. Desktop counts **any** inbound frame as liveness (`heartbeatLiveness: 'any-inbound'`, `json-rpc-gateway.ts:223`).
- actions: an unhandled server request must be answered `-32601` so the backend does not block for its full deadline (clarify blocks 3600 s).
- data: `apps/shared/src/json-rpc-channel.ts` (`JsonRpcRequestChannel`), `apps/shared/src/json-rpc-gateway.ts` (`JsonRpcGatewayClient`, `GatewayEventHub`).
- **ios note:** `HermesGatewaySocket` already builds `{"jsonrpc":"2.0","id":<n>,"method":...}` — it must add: (a) a `result`/`error` dispatcher keyed by id, (b) the `"method":"event"` notification branch, (c) a `"method":"approval"`-style server-request branch that replies with a **string** id, (d) the 15 s `gateway.ping` keepalive.

### Connect handshake and readiness
- desktop files: `src/api/client.ts` (`HermesGateway.connect`, `readiness`), `src/api/dial-readiness.ts`, `apps/shared/src/json-rpc-gateway.ts` (`fetchReplay`), `electron/gateway-ws-probe.ts` (`probeGatewayWebSocket`)
- purpose: The socket is only "ready" once the peer advertises its protocol; a canonical gateway is one that says so.
- shows:
  - First frame from the server is `gateway.ready`:
    ```ts
    // apps/shared/src/gateway-contract.generated.ts:6048
    export interface GatewayReadyPayload {
      skin: SkinPayload
      change_events: boolean
      replay_epoch: string
      heartbeat?: boolean | null
      session_authority?: boolean | null
    }
    ```
  - On `gateway.ready` the client answers with two `client.capabilities` calls (`json-rpc-channel.ts:596-619`):
    ```ts
    this.request<Partial<ClientCapabilitiesResult> | null>('client.capabilities', { server_requests: true })
    ...
    void Promise.resolve(this.options.clientIdentity()).then(client => this.request('client.capabilities', { client }))
    ```
    The reply tells the client what the peer supports: `declines_not_shown`, `canonical_clarify_batch`, `client_activity`.
  - `session_authority === true` ⇒ **canonical** wire (`hermes-gateway-v1`); otherwise legacy.
  - Canonical only: the client announces itself with `client.capabilities {desktop_local:true}` on attach, and calls `client.capabilities {client:{name,version,kind}}` once per connection.
- actions: after a reconnect, fetch the missed events with `session.events.since` (`replay_epoch` + `seq` watermarks); the client keeps one cursor per session and a `replay_epoch` per process.
- data: `apps/shared/src/json-rpc-gateway.ts` (`lastSeenSeq`, `replayEpoch`, `REPLAY_CURSOR_MAX = 256`).
- **ios note:** implement `gateway.ready` → `client.capabilities` before sending anything else; without `server_requests:true` the backend fails every clarify/approval for the client instead of stalling the agent.

### Client → server methods (full list)
- desktop files: `apps/shared/src/gateway-contract.generated.ts` (`RPC_METHODS`, `CANONICAL_RPC_METHODS`, `RpcMethods`, `CanonicalRpcMethods`)
- purpose: Every RPC the gateway serves. Payload shapes live in the same generated file (`RpcMethods[method].params` / `.result`).
- shows (legacy + shared surface, `RPC_METHODS`):
  ```
  agents.list, approval.pending, approval.received, approval.respond,
  billing.auto_reload, billing.charge, billing.charge_status, billing.keep_going_on_credits,
  billing.state, billing.step_up,
  bot_delivery.list, bot_relay.deliver, bot_relay.outbox.drain, bot_relay.reply, bot_relay.roster.sync,
  browser.manage, clarify.lock, cli.exec, client.activity, client.capabilities, clipboard.paste,
  command.dispatch, command.resolve, commands.catalog, complete.path, complete.slash,
  config.get, config.set, config.show, connection.respond,
  connectors.accounts, connectors.accounts.remove, connectors.accounts.rename, connectors.catalog,
  connectors.connect, connectors.list, connectors.operation.status, connectors.operation.wake,
  connectors.policy.get, connectors.policy.set, connectors.tools,
  cron.manage, delegation.pause, delegation.status, diagnostics.share_nous,
  display.install, display.lease.acquire, display.lease.release, display.observe, display.start,
  display.status, display.stop, display.switchSandboxImage, display.thumbnail,
  file.attach, free_tier.ack_notice, free_tier.challenge_result, free_tier.claim_nudge,
  free_tier.provision, free_tier.status,
  gateway.capabilities, groups.approve, groups.attachment.download, groups.attachment.upload,
  groups.capabilities, groups.context, groups.continue, groups.create, groups.demote, groups.disband,
  groups.discard, groups.list, groups.log, groups.peer.invite, groups.peer.register,
  groups.peer.revoke, groups.promote, groups.rename, groups.replica_state, groups.replicate,
  groups.retry, groups.send, groups.state, groups.stop,
  handoff.fail, handoff.request, handoff.state,
  i18n.catalog, i18n.languages,
  image.attach, image.attach_bytes, image.detach, image.generate, image.render, input.detect_drop,
  insights.get,
  learning.delete, learning.detail, learning.edit, learning.frames,
  llm.oneshot, machine.facts,
  mcp.catalog, mcp.servers.add, mcp.servers.list, mcp.servers.oauth.callback, mcp.servers.oauth.cancel,
  mcp.servers.oauth.poll, mcp.servers.oauth.start, mcp.servers.remove, mcp.servers.set_api_key,
  mcp.servers.status, mcp.servers.test,
  message.react, model.disconnect, model.options, model.save_key,
  onboarding.set_run, onboarding.skip, onboarding.start, onboarding.state, paste.collapse, pdf.attach,
  pet.cancel, pet.cells, pet.disable, pet.export, pet.gallery, pet.generate, pet.generate.status,
  pet.hatch, pet.info, pet.info.meta, pet.remove, pet.rename, pet.scale, pet.select, pet.thumb,
  ping, plugins.catalog.lookup, plugins.list, plugins.manage, preview.restart,
  process.kill, process.list, process.stop,
  profiles.configure, profiles.create, profiles.describe, profiles.get_asset, profiles.list,
  profiles.set_asset,
  project.facts, projects.add_folder, projects.archive, projects.create, projects.delete,
  projects.discover_repos, projects.for_cwd, projects.get, projects.list, projects.project_sessions,
  projects.record_repos, projects.remove_folder, projects.set_active, projects.set_primary,
  projects.tree, projects.update,
  prompt.background, prompt.btw, prompt.submit,
  reload.env, reload.mcp, request.answer,
  rollback.diff, rollback.list, rollback.restore,
  session.activate, session.active_list, session.archive, session.branch, session.branch_stored,
  session.branch_whole, session.close, session.compress, session.context_breakdown, session.control,
  session.control.read, session.create, session.cwd.set, session.delete, session.events.since,
  session.events.stats, session.foreign.import, session.foreign.list, session.foreign.preview,
  session.history, session.interrupt, session.list, session.most_recent, session.redirect,
  session.resume, session.save, session.set_hidden, session.status, session.steer, session.title,
  session.undo, session.usage, session.workspace.move,
  setup.runtime_check, setup.status,
  shared_metrics.desktop_daily, shared_metrics.desktop_dislike, shared_metrics.desktop_feature_use,
  shared_metrics.desktop_friction, shared_metrics.desktop_long_frames, shared_metrics.desktop_onboarding,
  shared_metrics.set, shared_metrics.slash_command, shared_metrics.startup_latency,
  shared_metrics.status, shared_metrics.update_run,
  shell.exec, skills.manage, skills.reload, slash.exec, spawn_tree.list, spawn_tree.load,
  spawn_tree.save,
  subagent.interrupt, subagent.list, subagent.roster, subagent.steer, subagent.tail,
  subscription.change, subscription.preview, subscription.resume, subscription.state,
  subscription.upgrade, system.battery, terminal.resize,
  tools.configure, tools.list, tools.show, toolsets.list, usage.bars,
  vault.add, vault.list, vault.lock, vault.preview.fill, vault.remove, vault.source.set, vault.sources,
  vault.unlock, verification.status,
  voice.record, voice.toggle, voice.tts,
  wake.feed, wake.pause, wake.resume, wake.start, wake.status, wake.stop
  ```
- shows (canonical-only surface, `CANONICAL_RPC_METHODS` — what a `session_authority: true` gateway serves):
  ```
  a2a.forward, approval.respond, bot_relay.cancel, bot_relay.deliver, bot_relay.settle,
  clarify.lock, clarify.respond, command.observe, config.get, config.set,
  cron.cancel, cron.recover, cron.status, cron.submit,
  groups.approve, groups.attachment.download, groups.attachment.upload, groups.create,
  groups.discard, groups.peer.invite, groups.peer.register, groups.peer.revoke, groups.retry,
  image.attach_bytes, inbox.list, inbox.read, kanban.run, profiles.list,
  prompt.cancel, prompt.receipt, prompt.replace_queued, prompt.resolve_unknown,
  prompt.steer_queued, prompt.submit,
  rollback.session_diff, runtime.describe, session.account_usage, session.automation,
  session.create, session.detach, session.events.since, session.export, session.info,
  session.interrupt, session.list, session.mutate, session.prune, session.redirect,
  session.resume, session.stats, session.steer, session.transcript,
  shell.exec, worker.adopt, worker.persist, worker.register
  ```
- actions: the desktop's canonical adapter rewrites several legacy names onto the canonical wire (`src/api/canonical-protocol.ts`): `session.title`/`session.archive`/`session.compress`/`session.rewind`/`session.model`/`session.branch*` → `session.mutate`; `session.activate` → `session.resume`; `slash.exec`/`config.set`/`session.cwd.set`/`session.workspace.move` → `session.mutate` when they carry a canonical operation; a truncating `prompt.submit` → `session.rewind` then a fresh `prompt.submit`.
- data: `src/api/client.ts` (`HermesGateway.request` → `protocol.prepare` / `protocol.wire`), `src/api/canonical-protocol.ts`.
- **ios note:** an iOS client talking to a **canonical** gateway should speak `CANONICAL_RPC_METHODS` only; talking to an **older** gateway must use the legacy names. Detect with `gateway.ready.session_authority === true` and branch once, exactly as `src/api/client.ts` does (`this.canonical = event.payload?.session_authority === true`).

### Server → client requests
- desktop files: `apps/shared/src/gateway-contract.generated.ts` (`SERVER_REQUEST_METHODS`, `ServerRequestMap`), `src/api/client.ts` (`deliverCanonicalPrompt`), `src/app/session/hooks/use-message-stream/gateway-event/input-requests.ts`
- purpose: The backend asks the *client* a question and blocks the turn until it answers.
- shows (`SERVER_REQUEST_METHODS`):
  ```
  approval, clarify, display.install.sudo, preview.act, preview.read, secret, setup_beat,
  sudo, terminal.read, theme.apply, theme.pick, tour, vault.code, vault.save_login,
  vault.unlock_prompt, window.read
  ```
  The canonical gateway also delivers approvals/clarifies as **events** (`approval.request` / `clarify.request`, keyed by `prompt_id`) that the desktop projects onto the same request registry and answers with `approval.respond` / `clarify.respond`:
  ```ts
  // src/api/client.ts:57-60
  const CANONICAL_PROMPT_EVENTS: Record<string, 'approval' | 'clarify'> = {
    'approval.request': 'approval',
    'clarify.request': 'clarify'
  }
  ```
- actions: answer with `{"jsonrpc":"2.0","id":"<srv id>","result":{...}}`; decline with `{"jsonrpc":"2.0","id":"<srv id>","error":{"code":4404,"message":"..."}}` (only when the peer advertised `declines_not_shown`).
- data: `apps/shared/src/json-rpc-channel.ts` (`deliverRequest`, `deliverOpenRequests` — a reconnect re-delivers unanswered requests from `result.open_requests`).
- **ios note:** an approval card on a phone is a modal sheet; the answer RPC is `approval.respond {session_id, execution_generation, prompt_id, choice}` and clarify is `clarify.respond {session_id, execution_generation, prompt_id, answer}` — note the **`execution_generation` fence**, and that a clarify answer is the empty string when skipped.

### Server → client events (full list)
- desktop files: `apps/shared/src/gateway-contract.generated.ts` (`GATEWAY_EVENT_TYPES`, `BackendGatewayEventMap`), `apps/shared/src/gateway-events.ts`, `src/app/session/hooks/use-message-stream/gateway-event/index.ts`
- purpose: Every notification the gateway pushes on the socket. All arrive as `{"method":"event","params":{"type":…}}`.
- shows (`GATEWAY_EVENT_TYPES`, 84 backend events):
  ```
  agent.print, agent.terminal.output, approval.cancelled, background.complete,
  billing.step_up.verification, bot_relay.outbox.pending, browser.progress, btw.complete,
  connection.request, connection.update, cron.changed,
  display.install.done, display.install.log, display.lease, display.status,
  error, free_tier.challenge, gateway.ready, groups.changed,
  message.complete, message.delta, message.interim, message.reaction, message.start,
  moa.aggregating, moa.phase, moa.progress, moa.reference,
  notice, notification.clear, notification.show, onboarding.ended,
  pairing.changed, pane.reveal, pet.changed, pet.generate.progress, pet.hatch.progress,
  platforms.changed, plugin.card, preview.close, preview.open,
  preview.restart.complete, preview.restart.progress, projects.changed,
  reaction, reasoning.available, reasoning.delta, request.cancel, review.summary,
  session.control.update, session.info, session.reclaimed, session.resume_progress,
  session.title, session.usage, sessions.changed, setup.ready, skills.changed,
  skin.changed, status.update,
  subagent.complete, subagent.progress, subagent.spawn_requested, subagent.start,
  subagent.thinking, subagent.tool,
  terminal.close, thinking.delta, tip.show, todo.updated,
  tool.complete, tool.generating, tool.output_risk, tool.progress, tool.start,
  voice.interrupted, voice.partial, voice.status, voice.transcript, wake.detected
  ```
  Plus client-local synthetic events the desktop adds (`apps/shared/src/gateway-events.ts`): `approval.request`, `approval.settled`, `clarify.request`, `clarify.settled`, `dashboard.new_session_requested`, `gateway.protocol_error`, `gateway.reconnecting`, `gateway.start_timeout`, `gateway.stderr`, `session.replay_gap`.
- actions: the desktop dispatches by an ordered family handler list, first taker wins (`src/app/session/hooks/use-message-stream/gateway-event/index.ts:88-103`): `handleLifecycleEvent`, `handleFreeTierEvent`, `handleOnboardingEvent`, `handleSessionInfoEvent`, `handleDeferredPickEvent`, `handleSessionUpdatedEvent`, `handleControlEvent`, `handleMessageStreamEvent`, `handleToolProgressEvent`, `handleToolEvent`, `handleInputRequestEvent`, `handleDesktopBridgeEvent`, `handlePluginCardEvent`, `handleStatusEvent`.
- data: `apps/shared/src/gateway-contract.generated.ts` (`BackendGatewayEventMap` holds every payload type).
- **ios note:** the event `type` string is the stable API — a Swift `enum HermesEventType: String` mirroring `GATEWAY_EVENT_TYPES` is the whole contract. Unknown types must be ignored, not fatal.

---

## Chat turn lifecycle

### Starting a turn
- desktop files: `src/app/session/hooks/use-prompt-actions/submit.ts` (`submitParams`), `src/app/session/hooks/use-prompt-actions/index.ts`, `src/api/canonical-protocol.ts` (`prepareCreate`, `prepareMutation`)
- purpose: `prompt.submit` is the one RPC that admits a user turn; its return is an **admission receipt**, not the turn.
- shows:
  ```ts
  // src/app/session/hooks/use-prompt-actions/submit.ts:1194
  const submitParams = (targetId: string) => ({
    session_id: targetId,
    text,
    submission_id: submissionId,
    ...(imageAttachments.length && { attachments: imageAttachments }),
    ...(interrupted && { interrupted }),
    ...(options?.displayKind === 'hidden' && { display_kind: 'hidden' }),
    ...($hudMode.get() && { surface: 'hud' }),
    ...(options?.surface && { surface: options.surface }),
    ...(options?.surface && options.voiceContext && { voice_context: options.voiceContext }),
    ...(options?.voiceTurn && { voice_turn: true }),
    ...((options?.fromQueue || queueAdmission) && { queued: true }),
    ...(titlePreview && { title_preview: titlePreview })
  })
  ```
  Canonical params (`CanonicalSubmitParams`): `{profile?, session_id, text, submission_id?, input_id?, queued?, attachments?:[{path,mime}], finite?, unattended?, hermes_launched?, surface?, voice_context?, interrupted?, voice_turn?, display_kind?:'hidden', title_preview?, turn_author?, api_text?, model_override?:{model,provider?,reasoning?}, clarify_batch?}`.
  The receipt (`AdmissionStatus`): `{admission_id, ref:{session_id,…}, sequence, status:'queued'|'started'|'unknown'|'terminal', outcome, authority_epoch, execution_generation}`.
  `submission_id` is a client-generated UUID and is the **idempotency key** — the gateway refuses a duplicate with `4094` ("already admitted") or `4000` (legacy backend rejecting the unknown key).
- actions: the composer also supports `clarify_batch: true` (one card for a multi-question clarify) — only when the peer advertised `canonical_clarify_batch`.
- data: `src/app/session/hooks/use-prompt-actions/submit.ts`, `src/app/session/hooks/use-prompt-actions/rewind.ts` (edit/regenerate → truncating submit), `src/api/client.ts` (`request('prompt.submit', …, PROMPT_SUBMIT_REQUEST_TIMEOUT_MS)` where `PROMPT_SUBMIT_REQUEST_TIMEOUT_MS = 1_800_000`).
- **ios note:** generate `submission_id = UUID().uuidString` per send and keep it across retries. **Do not time out the submit** at 30 s — the desktop allows 30 minutes because the ACK is not the completion.

### Session lifecycle (create / attach / resume)
- desktop files: `src/api/canonical-protocol.ts` (`prepareCreate`, `preparePayload`), `src/api/client.ts` (`attachForRequest`, `ATTACH_REQUIRED`), `src/app/session/hooks/use-prompt-actions/submit.ts`
- purpose: The owner refuses most session verbs unless **this socket** is attached to the session.
- shows:
  - `session.create` (canonical) params: `{profile?, request_id?, source:'gui', cwd?, row_cwd?, project_id?, model?, provider?, base_url?, api_key?, toolsets?, reasoning?, max_turns?, ignore_rules?, yolo?, safe_mode?, ignore_user_config?, skills?, checkpoints?, accept_hooks?, pass_session_id?, editor?, title?, hidden?, follow_profile_config?, service_tier?, cwd_explicit?, run_budget?, verbose?, client_env?, client?}` — the desktop only sends a whitelisted subset and **forces `source: 'gui'`**:
    ```ts
    // src/api/canonical-protocol.ts:549
    const allowed = new Set(['request_id','source','cwd','model','provider','toolsets','reasoning','profile','cols','title','hidden','follow_profile_config','service_tier','cwd_explicit','project_id'])
    const unsupported = Object.keys(params).filter(key => !allowed.has(key))
    if (unsupported.length) { throw new Error(`Canonical gateway does not support explicit session options: ${unsupported.join(', ')}`) }
    ```
  - `session.resume` params: `{profile?, session_id?, title?, latest?, workspace?, source?, editor?, api_key?, defer_history?, omit_messages?, cols?, display_projection?}`; result `CanonicalSnapshot`:
    ```ts
    { session_id, stored_session_id, messages, messages_omitted?, display_messages?, message_count,
      running, authority_epoch, replay_epoch, last_sequence, subscription_id, revision,
      execution_generation, pending: CanonicalPendingAdmission[], prompts: CanonicalPendingPrompt[],
      info: CanonicalSnapshotInfo, pending_connection?, todo_state?, open_requests? }
    ```
  - `session.list` params: `{profile?, scope?:'live'|'stored', limit?, title?, include_hidden?, workspace?, picker?, query?, cursor?}`.
  - **Attach rule** (`src/api/client.ts:68-84`): these verbs require a `session.resume` on the *same socket* first — `prompt.submit`, `approval.respond`, `clarify.respond`, `session.interrupt`, `session.redirect`, `session.steer`, `prompt.cancel`, `session.rewind`, `prompt.steer_queued`, `prompt.replace_queued`, `file.attach`, `image.attach_bytes`, `prompt.btw`, `prompt.background`, `preview.restart`.
- actions: `session.activate` (legacy) is sent as `session.resume` on the canonical wire.
- data: `src/api/client.ts` (`attachForRequest` → `session.resume {defer_history:true, omit_messages:true}`).
- **ios note:** before the first `prompt.submit` on a session, call `session.resume` on the same socket (you can omit messages). Keep `revision` and `execution_generation` from the snapshot — every later `session.mutate` must present `expected_revision`, and every control must present `execution_generation`.

### Streaming a turn (which events carry what)
- desktop files: `src/app/session/hooks/use-message-stream/gateway-event/message-stream.ts`, `.../tools.ts`, `.../session-info.ts`, `.../status.ts`, `apps/shared/src/gateway-contract.generated.ts`
- purpose: **Completion is signalled by an event, never by the RPC return**:
  ```ts
  // src/api/client.ts:40-48
  // prompt.submit is effectively fire-and-forget: turn completion is signaled by
  // stream / message.complete events, NOT by the RPC return.
  export const PROMPT_SUBMIT_REQUEST_TIMEOUT_MS = 1_800_000
  ```
- shows:
  - **Text deltas** — `message.delta`:
    ```ts
    export interface MessageDeltaPayload { text: string | null; rendered?: string | null; verbose?: boolean | null; turn_id?: string | null; segment?: number | null; offset?: number | null }
    ```
    `text: null` is a **segment boundary** (before tool lines), not an empty chunk. `segment` + `offset` (UTF-16 code units already sent) let a client drop a re-sent chunk.
  - **Turn open** — `message.start`: `{display_kind?, display_text?, notification_category?, text?, turn_id?}`.
  - **Interim commentary** — `message.interim`: `{text, already_streamed, turn_id?, segment?}` — seals the current segment as its own bubble.
  - **Reasoning** — `reasoning.delta` (`{text, rendered?, verbose?}`, streamed) and `reasoning.available` (a completed block); `thinking.delta` is the legacy channel.
  - **Tool calls** —
    `tool.generating` `{name}` (the model is still emitting the call — a status only),
    `tool.start` `{tool_id, name, context?, args?, args_text?, preview?, labels?}`,
    `tool.progress` `{tool_id, name, progress, total?, percent?, message?}`,
    `tool.complete` `{tool_id, name, args?, duration_s?, result?, summary?, result_text?, inline_diff?, todos?, revision?, labels?, image_path?}`,
    `tool.output_risk` `{tool_id, name, risk, findings[], redacted}`.
  - **Todos** — `todo.updated`: `{todos: unknown[], revision: number}` (a full snapshot, not a delta).
  - **Usage** — `session.usage` mid-turn and the authoritative final usage inside `message.complete`:
    ```ts
    export interface MessageCompletePayload { text?, usage?: Usage|null, status?: 'complete'|'error'|'interrupted'|null, reasoning?, warning?, response_previewed?, response_reused?, response_transformed?, billing?, failure_reason?, rendered?, error?, recoverable?, error_surface?, partial?, persisted_turn?, paused? }
    ```
    `SessionUsagePayload` carries `usage`, `input_tokens`, `output_tokens`, `cache_read_tokens`, `cache_write_tokens`, `total_tokens`, `reasoning_tokens`, `api_calls`, `context_tokens`, `context_length`, `compression_count`, `tokens_per_s`, `avg_latency_s`, `rate_limit?`, `active_subagents?`, `model?`.
  - **Terminal errors** — `error` `{message}` and `message.complete` with `status:'error'` + `error_surface {layer, code, retryable, provider?, model?, resets_at?, billing_url?, org_id?, usage_limit?}`.
  - **Status line** — `status.update` `{kind, text}`.
- actions: the desktop flushes queued deltas on `message.interim` / `tool.start` / `tool.complete` / `message.complete` so a tool boundary is a hard visual break.
- data: `src/app/session/hooks/use-message-stream/gateway-event/message-stream.ts` (`handleMessageStreamEvent`), `.../tools.ts` (`handleToolEvent`, `handleToolProgressEvent`), `.../session-info.ts` (`handleSessionInfoEvent`).
- **ios note:** treat `message.delta` as an append-only buffer keyed by `(turn_id, segment)` and re-render the visible bubble at ~30 fps; only commit the final text on `message.complete`. Model a tool call as one row keyed by `tool_id` (update it on `tool.progress`, seal it on `tool.complete`).

### Controlling a live turn
- desktop files: `src/api/client.ts`, `src/api/canonical-protocol.ts` (`preparePayload` → `session.interrupt`/`session.redirect`/`session.steer`), `src/app/session/hooks/use-prompt-actions/steering-session.ts`
- purpose: Stop / steer / redirect are generation-fenced RPCs, not fire-and-forget.
- shows:
  ```ts
  // src/api/canonical-protocol.ts:425-431
  if (method === 'session.interrupt' || method === 'session.redirect' || method === 'session.steer') {
    const generation = params.execution_generation ?? this.generations.get(canonicalSessionKey(params.session_id, params.profile))
    if (typeof generation !== 'number') { throw new Error('Session execution identity unavailable; reconnect before controlling this turn') }
    return { ...params, session_id: params.session_id, execution_generation: generation }
  }
  ```
  The generation comes from the last `session.info` / `message.*` event's `execution_generation`, or from the `session.resume` snapshot.
- actions: `session.interrupt` (stop), `session.redirect` (correct the running turn), `session.steer` (same), `prompt.steer_queued`, `prompt.replace_queued`, `prompt.cancel`.
- data: `apps/shared/src/gateway-contract.generated.ts` (`CanonicalControlParams`, `CanonicalCorrectionParams`).
- **ios note:** cache `execution_generation` per session from every event envelope and snapshot; a stale value is refused with `stale_generation`.

---

## Auth

### Native local grant (loopback only — not usable from a phone)
- desktop files: `electron/local-gateway.ts` (`mintLocalGatewayTicket`, `nativeGatewayHttpHeaders`, `nativeGrantPurpose`, `nativeGrantRoute`, `ticketScope`), `electron/local-gateway.ts` (`createLocalGatewayDials.headers`)
- purpose: The desktop's own credential: a one-use ticket minted over the gateway's private unix control socket, scoped to one profile home, one purpose, and (for REST) one exact origin.
- shows:
  - The unix control socket is `~/.hermes/gateway.sock`, or the pointer file `~/.hermes/gateway.sock.path` → `~/.hermes/hermes-gw-<sha256(home)[:16]>/control.sock`. The socket must be owner-only (mode `0600`); a group-writable home forces the mint through the Python bridge.
  - The mint request/response:
    ```ts
    // electron/local-gateway.ts:665-679
    socket.write(JSON.stringify({ protocol: 1, id: 1, verb: 'session-ticket',
      params: { profile_id: home, instance_id: endpoint.instance_id, purpose, ...ticketScope(purpose) } }) + '\n')
    ...
    const reply = JSON.parse(buffer.split('\n')[0]); const grant = reply.result
    if (!reply.ok || reply.protocol !== 1 || reply.id !== 1 || grant?.instance_id !== endpoint.instance_id
        || grant?.profile_id !== home || typeof grant?.ticket !== 'string') { throw new Error('Invalid gateway ticket') }
    ```
  - **REST header** (the only credential a native REST call carries):
    ```ts
    // electron/local-gateway.ts:379
    return grant.header ? { ...headers, 'X-Hermes-Gateway-Ticket': grant.ticket } : headers
    // electron/local-gateway.ts:524
    return { 'X-Hermes-Gateway-Ticket': await mintLocalGatewayTicket(...) }
    ```
    A fresh grant per HTTP retry; scoped to the endpoint's exact origin; never attached to arbitrary image URLs, web previews, provider voice endpoints, or remote media.
  - **WS**: the ticket travels as the subprotocol `hermes-gateway-ticket.<ticket>` (see above), and the `Origin` header is **stripped by Electron** for an unexpired one-use dial bound to the requesting window (`electron/local-gateway.ts:361-380`).
- actions: `purpose` selection (`nativeGrantPurpose`): `POST /api/profiles` → `native-profile-create`; `PATCH`/`DELETE /api/profiles/<name>` → `native-profile-registry`; everything else → `native-http`; `interactive` for the WS.
- data: `hermes_cli/dashboard_auth/native_http.py` (`HEADER = 'x-hermes-gateway-ticket'`, `authenticate_native_ws`, `redeem_audio_ws`).
- **ios note:** **this whole path is unavailable to a phone** — it needs a unix socket in the user's home directory. `X-Hermes-Gateway-Ticket` is also explicitly refused on `/api/ws` (`native_invalid`). Do not build the iOS client around it.

### Remote connection — URL + token (the LAN model for the phone)
- desktop files: `electron/connection-config.ts` (`normalizeRemoteBaseUrl`, `buildGatewayWsUrl`, `authModeFromStatus`, `resolveAuthMode`), `electron/gateway-download-transport.ts`, `electron/gateway-file-download-transport.ts`, `electron/oauth-rest-request.ts`
- purpose: The desktop's "Remote gateway" connection type: a URL the user typed plus a token the user pasted. **This is the shape an iOS app should copy.**
- shows:
  - The URL is normalized aggressively — a bare `host:port` is accepted and prefixed with `http://`:
    ```ts
    // electron/connection-config.ts:76-78
    if (!/^[a-z][a-z0-9+.-]*:\/\//i.test(value)) { value = `http://${value}` }
    ```
    and must be `http:` or `https:`; hash/query are stripped; a trailing `/` is removed.
  - **Auth mode detection** — one public probe decides everything:
    ```ts
    // electron/connection-config.ts:1198-1200
    function authModeFromStatus(statusBody) {
      return statusBody && statusBody.auth_required ? 'oauth' : 'token'
    }
    ```
    i.e. `GET {base}/api/status` → `auth_required: true` ⇒ OAuth gate ⇒ mint tickets; otherwise ⇒ legacy token mode.
  - **REST credential (token mode)**:
    ```ts
    // electron/gateway-download-transport.ts:20
    : options.bearer ? { Authorization: `Bearer ${options.bearer}` } : { 'X-Hermes-Session-Token': token }
    ```
    and the server side accepts either (`hermes_cli/web_server.py:302-313`):
    ```python
    def _has_valid_session_token(request: Request) -> bool:
        session_header = request.headers.get(_SESSION_HEADER_NAME, "")   # "X-Hermes-Session-Token"
        if session_header and hmac.compare_digest(session_header.encode(), _SESSION_TOKEN.encode()): return True
        auth = request.headers.get("authorization", "")
        return hmac.compare_digest(auth.encode(), f"Bearer {_SESSION_TOKEN}".encode())
    ```
    `_SESSION_TOKEN` is the deployment token (`HERMES_DASHBOARD_SESSION_TOKEN`).
  - **WS credential (token mode)**: `?token=<same token>` (see `buildGatewayWsUrl`).
  - **Gated mode, same `?token=`** — the token must verify against the dashboard auth session providers:
    ```python
    # hermes_cli/web_server_chat.py:311-341
    token = ws.query_params.get("token", "")
    if token:
        session = (_verify_access_token(view, access_token=token, audit=False)
                   if webapp_sign_in.access_token_works_alone(view, token) else None)
        if session is not None:
            _stamp_identity({"user_id": ..., "provider": ...}); return None, "token"
        return "token_invalid", "token"
    ```
    The legacy in-process `_SESSION_TOKEN` is **rejected** in gated mode ("a leaked `_SESSION_TOKEN` must not grant access"); in gated mode `?token=` must be a provider-verified **session access token**.
  - **Extra headers**: a saved per-connection header map is sent with every HTTP and WS request (for Cloudflare-Access-style proxies). Forbidden names are dropped: `authorization, connection, content-length, content-type, cookie, host, origin, referer, te, trailer, transfer-encoding, upgrade, x-hermes-session-token` (`electron/connection-config.ts:346-361`).
- actions: the desktop tests a remote by exercising the leg it will actually use — a live WS upgrade, not just `GET /api/status` (`electron/gateway-ws-probe.ts`).
- data: `electron/connection-config.ts`, `electron/gateway-ws-probe.ts`, `electron/remote-lifecycle.ts`.
- **ios note:** `HermesClient` should send `Authorization: Bearer <token>` **or** `X-Hermes-Session-Token: <token>` (the latter is what the desktop's token mode sends and what a `hermes serve` deployment token expects), and `HermesGatewaySocket` should put the same token in `?token=`. Probe `GET /api/status` once and branch on `auth_required`.

### Remote connection — OAuth / native bearer (the phone-friendly sign-in)
- desktop files: `electron/oauth-rest-request.ts` (`mintGatewayWsTicket`, `requestWithOauthFallback`), `electron/native-access-token.ts`, `hermes_cli/dashboard_auth/native_flow.py`, `hermes_cli/dashboard_auth/routes.py`
- purpose: A phone has no browser session cookie; the **RFC 8252 native-app flow** gives it bearer tokens in a JSON body.
- shows:
  - The flow: `POST /auth/native/authorize` (gateway brokers the upstream login, stashing a PKCE challenge keyed by an opaque `broker_state`) → upstream callback or password login mints a one-time code bound to the PKCE challenge → `POST /auth/native/token`:
    ```python
    # hermes_cli/dashboard_auth/routes.py:708
    @router.post("/auth/native/token", name="auth_native_token")
    async def auth_native_token(request: Request, body: _NativeTokenBody):
        session = native_flow.redeem_code(code=body.code, code_verifier=body.code_verifier)
        ...
        return _bearer_payload(session)
    ```
    Body `{code, code_verifier}`; TTLs: pending 600 s, code 120 s, single use. `POST /auth/native/refresh` `{refresh_token}` rotates it.
  - **REST** with the bearer: `Authorization: Bearer <access_token>` (the desktop's native-first leg, `electron/oauth-rest-request.ts:44-54`).
  - **WS ticket mint**:
    ```ts
    // electron/oauth-rest-request.ts:130-137
    export async function mintGatewayWsTicket(baseUrl, deps, headers = {}) {
      const url = `${baseUrl}/api/auth/ws-ticket`
      const options = { method: 'POST', timeoutMs: 8_000, headers, replayOn401: true }
    ```
    Server side (`hermes_cli/dashboard_auth/routes.py:686-698`):
    ```python
    @router.post("/api/auth/ws-ticket", name="auth_ws_ticket")
    async def api_auth_ws_ticket(request: Request):
        sess = _require_session(request)
        ticket = mint_ticket(user_id=sess.user_id, provider=sess.provider, issuer=sess.issuer, extra=...)
        return {"ticket": ticket, "ttl_seconds": TTL_SECONDS}
    ```
    `TTL_SECONDS` is 30 — **single use, 30 s**. Mint one per connect, immediately before the upgrade.
  - Then `ws(s)://host/api/ws?ticket=<ticket>`.
- actions: on a 401/403 the desktop re-mints; on a transport failure it retries with backoff; only a *confirmed* 401/403 means re-auth (`electron/connection-config.ts` `isGatewayAuthRejection`).
- data: `hermes_cli/dashboard_auth/native_flow.py`, `hermes_cli/dashboard_auth/ws_tickets.py`, `hermes_cli/dashboard_auth/routes.py`.
- **ios note:** **this is the recommended phone sign-in.** iOS cannot hold a browser cookie; it can hold a bearer in the Keychain. Flow: native authorize → code → `POST /auth/native/token` → store `{access_token, refresh_token}` in the Keychain → `Authorization: Bearer <access>` for REST → `POST /api/auth/ws-ticket` → `?ticket=` for the socket, re-minted every reconnect.

### Remote connection — SSH
- desktop files: `electron/ssh-connection.ts` (`forwardSpec`, `buildMasterArgs`, `forward`), `electron/backend-health.ts`
- purpose: The desktop reaches a remote Hermes by tunnelling its **loopback** API to the local machine.
- shows:
  ```ts
  // electron/ssh-connection.ts:434-436
  function forwardSpec(localPort, remotePort, remoteHost = '127.0.0.1') {
    return `127.0.0.1:${localPort}:${remoteHost}:${remotePort}`
  }
  ```
  The local end is bound to `127.0.0.1` **only** — never `0.0.0.0` — so the tunnel is not itself a LAN exposure. The remote side runs `hermes serve` and the desktop then speaks the ordinary token/OAuth path to `http://127.0.0.1:<localPort>`.
- actions: `ssh -N -L` per tunnel (no-mux) or `ssh -O forward` against a ControlMaster; the remote Hermes path and profile are configurable (`remoteHermesPath`, `remoteProfile`).
- data: `electron/ssh-connection.ts`, `electron/connection-config.ts` (`normalizeSshConfig`).
- **ios note:** SSH is not a phone feature. The **URL + token** and **OAuth bearer** paths above are the phone equivalents, and both work over plain HTTP on a LAN.

---

## Blockers and LAN facts for the phone

### Does the gateway bind 0.0.0.0?
- desktop files: `gateway/run_api.py` (`start_gateway_api`), `hermes_cli/subcommands/dashboard.py` (`_add_server_runtime_args`), `hermes_cli/web_server_boundary.py` (`should_require_auth`), `hermes_cli/webapp_access.py` (`lan_address`, `access_status`)
- purpose: The canonical local gateway is **loopback-only**; a LAN-exposed gateway is a deliberate, configured choice.
- shows:
  ```python
  # gateway/run_api.py:265
  async def start_gateway_api(runner, *, host: str = "127.0.0.1", port: int = 0, webapp=None) -> GatewayAPIHandle:
  ```
  ```python
  # hermes_cli/web_server_boundary.py:137-144
  def should_require_auth(host: str, allow_public: bool = False) -> bool:
      """True iff the auth gate must be active: any non-loopback bind.
      RFC1918 / CGNAT / link-local are deliberately PUBLIC — a hostile LAN device
      is the threat model. ``allow_public`` (legacy ``--insecure``) is accepted for
      old launch scripts but IGNORED since the June 2026 hermes-0-day campaign."""
      return host not in _LOOPBACK_HOST_VALUES
  ```
  ```python
  # hermes_cli/subcommands/dashboard.py:19-25
  parser.add_argument("--host", default="127.0.0.1", help="Host (default 127.0.0.1)")
  parser.add_argument("--insecure", action="store_true",
      help="DEPRECATED / NO-OP. Formerly bypassed auth on a non-loopback bind. ...")
  ```
  **So: a non-loopback bind ALWAYS engages the auth gate.** `--insecure` no longer disables it.
- actions: the documented LAN switch is the **Web Access** feature (Desktop → Settings → Web Access): `webapp.host: 0.0.0.0` in the gateway home's `config.yaml`, opened at `http://<LAN address>:<port>`; the wildcard bind engages the sign-in gate (`hermes_cli/webapp_access.py:8-10`).
- data: `GET /api/webapp-access/status` →
  ```ts
  export interface WebAccessStatus {
    enabled: boolean
    gateway: { multi_account_sign_in?: string[]; reason: null|string; state: 'off'|'serving'|'starting'|'stopped'|'unavailable'; url: null|string }
    lan_address: null|string
    mode: 'local' | null | 'lan' | 'public'
    nous_signed_in: boolean
    port: number
    public_url: string
    restart_failure?: { exit_code?: number; pid?: number; reason?: string }
    start_progress?: { started_at: number; step: string }
  }
  ```
  `lan_address` is the machine's primary LAN IPv4 (`hermes_cli/webapp_access.py:40-49` — a UDP probe to `10.255.255.255:1`, no packet sent).
- **ios note:** the phone's "server address" is exactly `http://{lan_address}:{port}` from that endpoint. The Web Access listener serves **both** the SPA and the API on the same port, so `/api/ws` lives there too.

### Is there a CORS / Origin check on the WebSocket?
- desktop files: `hermes_cli/web_server_boundary.py` (`ws_host_origin_reason`, `_is_accepted_host`, `is_trusted_local_origin`), `hermes_cli/web_server_chat.py` (`_ws_auth_reason`), `gateway/run_api.py`
- purpose: Two separate checks — a **Host** check (DNS-rebinding defence) and an **Origin** check — and both are browser-shaped.
- shows:
  ```python
  # hermes_cli/web_server_boundary.py:277-305
  def ws_host_origin_reason(ws, state) -> Optional[str]:
      bound_host = getattr(state, "bound_host", None)
      if not bound_host: return None
      trusted_public_hosts = getattr(state, "trusted_public_hosts", frozenset())
      companion = bool(getattr(state, "loopback_companion", None))
      host_header = ws.headers.get("host", "")
      if not _is_accepted_host(host_header, bound_host, trusted_public_hosts, companion):
          return f"host_mismatch host={host_header or '?'} bound={bound_host}"
      origin = ws.headers.get("origin", "")
      if not origin: return None          # <-- NO Origin header => ALLOWED
      ...
      if parsed is None or not parsed.netloc or not _is_accepted_host(parsed.netloc, bound_host, trusted_public_hosts, companion):
          return f"origin_mismatch origin={origin} bound={bound_host}"
  ```
  `_is_accepted_host` drops the port and accepts: the exact bound host, loopback aliases when bound to loopback, operator-declared public hosts, or **any** host when the bind is `0.0.0.0` / `::` ("no protection possible at this layer").
  The CORS allow-list for HTTP is documented in the same file (`web_server_boundary.py:223-231`): the backend's own loopback origin (its own bound port), the configured `dashboard.public_url`, and the desktop dev renderer — **never** `*`.
- actions: none required of the phone — the Origin check is skipped when no Origin header is sent, and the server's own comment says so explicitly: *"the mobile app sends no Origin, #147361"* (`gateway/run_api.py:546-547`).
- data: `hermes_cli/web_server_boundary.py`, `gateway/run_api.py`.
- **ios note:** **CORS is irrelevant to a native app** — it is a browser mechanism and `URLSession` does not enforce it. `URLSessionWebSocketTask` does **not** send an `Origin` header by default, which is exactly what the server wants. Do not add one. The `Host` header is set automatically to the host you dialled, which satisfies `_is_accepted_host` for a specific-address bind and is irrelevant on a `0.0.0.0` bind.

### Does the ticket handshake need a browser Origin header?
- desktop files: `gateway/run_api.py` (admission middleware), `hermes_cli/web_server_chat.py` (`_ws_auth_reason`, `_consume_ws_ticket`)
- purpose: The **native** ticket requires a loopback peer and *refuses* an Origin; the **browser/OAuth** ticket requires neither.
- shows:
  ```python
  # gateway/run_api.py:545-566
  native_peer = bool(ws.client) and ws.client.host in {'127.0.0.1', '::1'}
  if reason == 'none' or ws.headers.get('origin') or (reason == 'ok' and not native_peer):
      return await self.app(scope, receive, send)          # -> the normal handler
  if (reason != 'ok' or ... or ws.headers.get('origin') or not native_peer):
      await ws.close(code=4403); return
  grant = self.runner.session_ticket_store.redeem(ticket, profile_id=None, purpose='interactive')
  ```
  So the native path is **loopback-only AND Origin-free**. A remote client presenting the same subprotocol falls through to `_ws_auth_reason`, which consumes a ticket from `?ticket=` **or** the subprotocol (`_consume_ws_ticket`) — but only a ticket the *browser/OAuth* issuer minted.
- actions: for a phone — mint `POST /api/auth/ws-ticket` with the bearer, then `?ticket=`. Send **no** Origin header.
- data: `hermes_cli/dashboard_auth/ws_tickets.py` (browser ticket store, 30 s, single use), `gateway/session_ticket_store` (native store).
- **ios note:** the ticket must be minted **immediately before** each upgrade (30 s TTL, single use) — the desktop does exactly this (`freshGatewayWsUrl` in `electron/main.ts:7451-7478`: *"OAuth WS tickets are single-use with a ~30s TTL, so the ticket baked into the cached connection's wsUrl is stale on the second connect"*).

### Peer-IP check
- desktop files: `hermes_cli/web_server_boundary.py` (`ws_client_reason`)
- purpose: A **loopback** bind refuses non-loopback peers outright.
- shows:
  ```python
  # hermes_cli/web_server_boundary.py:200-220
  def ws_client_reason(ws, state) -> Optional[str]:
      if getattr(state, "auth_required", False): return None      # gated => any peer allowed
      bound_host = (getattr(state, "bound_host", "") or "").strip().lower()
      if bound_host and bound_host not in _LOOPBACK_HOSTS: return None
      client_host = ws.client.host if ws.client else ""
      if not client_host: return f"missing_or_empty_peer bound={bound_host or '?'}"
      if client_host in _LOOPBACK_HOSTS: return None
      return f"peer_not_loopback peer={client_host} bound={bound_host or '?'}"
  ```
- actions: the refusal closes the socket with code **4408** (`peer_not_allowed`); the origin/host mismatch closes with **4403**.
- data: `hermes_cli/web_server_chat.py` (`_ws_gate`).
- **ios note:** a phone **must** reach a gateway bound to a non-loopback address (`--host 0.0.0.0` / the Web Access LAN mode). Against a loopback-only gateway it is refused with 4408 regardless of credentials.

### Other transport surfaces a phone may need
- desktop files: `src/lib/sibling-ws-url.ts`, `src/lib/voice-playback.ts`, `src/plugins/hermes-bots/screen-connection.ts`, `electron/gateway-file-download-transport.ts`
- purpose: Not every stream is JSON-RPC; a few ride sibling WebSocket paths beside `/api/ws`, and files ride plain HTTP.
- shows:
  - Sibling WS paths (same origin, same credential policy): `/api/audio/speak-stream`, `/api/audio/transcribe-stream`, `/api/display/ws` (Bot Screen RFB), `/api/host-terminal`.
  - REST file download: `GET /api/fs/download` (streaming) with a 404-only fallback `GET /api/fs/read-data-url`; remote media uses `GET /api/files/stream`.
  - `GET /api/files/download` accepts `?token=` (the only query-token REST path: `_QUERY_TOKEN_API_PATHS = {"/api/files/download"}`).
- actions: each sibling socket needs its own credential where the gateway's ticket is scoped to one socket ("A ticket minted for one socket opens no other").
- data: `src/lib/sibling-ws-url.ts` (`resolveSiblingWsUrl`), `electron/gateway-download-transport.ts`, `electron/gateway-file-download-transport.ts`.
- **ios note:** the phone's voice capture/transcription should use `POST /api/audio/transcribe` (REST, already in the contract) rather than the sibling WS; the Bot Screen RFB socket is not portable to iOS.

---

## Quick reference for the iOS networking layer

- desktop files: `HermesIOS/Core/Networking/HermesClient.swift`, `HermesIOS/Core/Networking/HermesGatewaySocket.swift`, `apps/desktop/src/api/client.ts`, `apps/shared/src/json-rpc-channel.ts`
- purpose: The concrete deltas the current Swift code needs.
- shows:
  - `HermesClient` sends `Authorization: Bearer <apiKey>` + `X-Api-Key: <apiKey>` on every call. The gateway does **not** read `X-Api-Key`; it reads `Authorization: Bearer <session token>` (loopback/gated) or `X-Hermes-Session-Token: <session token>`. Send `X-Hermes-Session-Token` for a deployment token; send `Authorization: Bearer <oauth access token>` for a native-app bearer.
  - `HermesGatewaySocket.connect()` builds `{baseURL}/api/ws` with **no query credential** and sends `Authorization`/`X-Api-Key` headers on the upgrade. The gateway reads the WS credential from `?token=` / `?ticket=` / the subprotocol — **not** from `Authorization`. This must change.
  - `HermesGatewaySocket` already speaks `{"jsonrpc":"2.0","id":<n>,"method":…}`; it is missing the `result`/`error` dispatch, the `"method":"event"` branch, the server-request branch (string ids), and the 15 s `gateway.ping`.
  - `store.lanAddress` (from the contract) should be populated from `GET /api/webapp-access/status` → `lan_address` + `port`, and the derived base URL is `http://{lan_address}:{port}`.
- actions: the connection sequence a phone should implement:
  1. `GET {base}/api/status` → read `auth_required` → choose token mode vs OAuth mode.
  2. Token mode → keep the token; OAuth mode → run the RFC 8252 native flow and keep `{access_token, refresh_token}` in the Keychain.
  3. REST: `Authorization: Bearer …` or `X-Hermes-Session-Token: …`; every call scoped with `?profile=`.
  4. Socket: mint `POST /api/auth/ws-ticket` (OAuth mode) or build `?token=` (token mode) → connect to `{base}/api/ws` with `Sec-WebSocket-Protocol: hermes-gateway-v1` and **no Origin header**.
  5. On `gateway.ready` → send `client.capabilities {server_requests:true}` (+ `{client:{name:"hermes-ios"}}`).
  6. `session.resume` before the first `prompt.submit` on a session; cache `revision` + `execution_generation`.
  7. `prompt.submit {session_id, text, submission_id}`; consume `message.delta` / `tool.*` / `session.usage` / `message.complete` events.
- data: `apps/shared/src/gateway-contract.generated.ts` is the machine-readable source of truth for every payload shape.
- **ios note:** treat `apps/shared/src/gateway-contract.generated.ts` as the schema to generate Swift models from — it is regenerated from the Python contracts and CI-fails on drift, so it never lies about a field the backend stopped sending.
