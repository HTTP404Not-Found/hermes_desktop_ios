import Foundation

/// The Hermes gateway's JSON-RPC socket.
///
/// Contract (from the desktop's transport inventory):
///
/// - The URL is the gateway's REST origin with the path `/api/ws`, and the
///   credential travels in the **query string** (`?token=`, or `?ticket=` from
///   `POST /api/auth/ws-ticket`). The gateway never reads `Authorization` on
///   the socket upgrade.
/// - The subprotocol is always `hermes-gateway-v1`. The ticket subprotocol
///   form (`hermes-gateway-ticket.<ticket>`) is granted only to a loopback
///   peer, so a phone cannot use it.
/// - One JSON-RPC 2.0 object per text frame. Requests carry a numeric id;
///   responses echo it; events arrive as `{"method":"event","params":{type,…}}`;
///   server requests carry a **string** id and must be answered or the
///   backend blocks the turn.
/// - The server's first frame is `gateway.ready`; the client answers with
///   `client.capabilities {server_requests:true}` before anything else.
actor HermesGatewaySocket {

    // MARK: Types

    struct ServerRequest: Sendable, Hashable {
        var id: String
        var method: String
        var params: [String: HermesValue]
        /// A canonical gateway delivers approvals and clarifies as events keyed
        /// by `prompt_id`; those are answered with the `*.respond` RPC rather
        /// than with a JSON-RPC response to the id.
        var answersViaRPC: Bool = false
    }

    private struct Pending {
        let method: String
        let continuation: CheckedContinuation<HermesValue, Error>
    }

    // MARK: State

    private var baseURL: URL?
    private var token: String?
    /// Mints a single-use ticket per upgrade for a signed-in session.
    private var ticketProvider: (@Sendable () async -> String?)?
    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var nextRequestID = 1
    private var pending: [Int: Pending] = [:]
    private var listeners: [UUID: AsyncStream<HermesStreamEvent>.Continuation] = [:]
    private var requestListeners: [UUID: AsyncStream<ServerRequest>.Continuation] = [:]
    private var settlementListeners: [UUID: AsyncStream<String>.Continuation] = [:]
    /// The subagent frames arrive on their own channel: the turn's event enum
    /// belongs to the store's owner, and a subagent frame must not be
    /// mistaken for a turn frame.
    private var subagentListeners: [UUID: AsyncStream<HermesSubagentEvent>.Continuation] = [:]
    private var heartbeatTask: Task<Void, Never>?
    private var isCanonical = false
    private var capabilities: HermesValue = .null

    /// The subprotocol the canonical gateway speaks.
    static let subprotocol = "hermes-gateway-v1"
    private static let heartbeatInterval: Duration = .seconds(15)

    // MARK: Configuration

    func configure(baseURL: URL?, token: String?) {
        self.baseURL = baseURL
        self.token = token
    }

    /// Sign-in mode: every upgrade carries a freshly minted ticket, because a
    /// ticket is single-use and expires in about thirty seconds.
    func setTicketProvider(_ provider: (@Sendable () async -> String?)?) {
        self.ticketProvider = provider
    }

    var isConnected: Bool { socket != nil }

    /// True once the peer advertised `session_authority` — a canonical gateway
    /// serves a different RPC surface than an older one.
    var isCanonicalGateway: Bool { isCanonical }

    // MARK: Connection

    func connect() async throws {
        if socket != nil { return }
        guard let baseURL else { throw HermesError.notConfigured }

        var components = URLComponents(
            url: baseURL.appendingPathComponent("/api/ws"),
            resolvingAgainstBaseURL: false
        )
        // `webSocketTask(with:)` raises an Objective-C exception — not a Swift
        // error — for anything but `ws`/`wss`, and the configured base URL is
        // always an HTTP origin. The desktop rewrites the scheme the same way.
        switch baseURL.scheme?.lowercased() {
        case "https", "wss": components?.scheme = "wss"
        default: components?.scheme = "ws"
        }
        if let ticketProvider {
            if let ticket = await ticketProvider(), !ticket.isEmpty {
                components?.queryItems = [URLQueryItem(name: "ticket", value: ticket)]
            }
        } else if let token, !token.isEmpty {
            components?.queryItems = [URLQueryItem(name: "token", value: token)]
        }
        guard let url = components?.url else { throw HermesError.transport("無法建立 socket 網址") }

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        let session = URLSession(configuration: configuration)
        self.session = session

        let task = session.webSocketTask(with: url, protocols: [Self.subprotocol])
        task.resume()
        socket = task

        receiveLoop(task)
        startHeartbeat()
    }

    func disconnect() {
        heartbeatTask?.cancel()
        heartbeatTask = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
        for pending in pending.values {
            pending.continuation.resume(throwing: HermesError.transport("連線已關閉"))
        }
        pending.removeAll()
        for continuation in listeners.values { continuation.finish() }
        listeners.removeAll()
        for continuation in requestListeners.values { continuation.finish() }
        requestListeners.removeAll()
        for continuation in settlementListeners.values { continuation.finish() }
        settlementListeners.removeAll()
        for continuation in subagentListeners.values { continuation.finish() }
        subagentListeners.removeAll()
    }

    func cancel() {
        disconnect()
    }

    // MARK: JSON-RPC

    /// Call a gateway method and await its result.
    @discardableResult
    func call(
        _ method: String,
        params: [String: HermesValue] = [:]
    ) async throws -> HermesValue {
        try await connect()

        let id = nextRequestID
        nextRequestID += 1

        var payload: [String: HermesValue] = [
            "jsonrpc": .string("2.0"),
            "id": .number(Double(id)),
            "method": .string(method),
        ]
        if !params.isEmpty {
            payload["params"] = .object(params)
        }

        // The waiter is registered BEFORE the request goes out. A fast answer
        // — `complete.slash` answers in a millisecond — could arrive while
        // this function was still sending, and an answer with no waiter
        // registered is dropped: the caller then waited forever. That showed
        // up as an empty command palette and as the occasional RPC that never
        // answered.
        return try await withCheckedThrowingContinuation { continuation in
            Task { [weak self] in
                guard let self else { return }
                // Registered on the actor before the request goes out.
                await self.register(id: id, method: method, payload: payload, continuation: continuation)
            }
        }
    }

    /// Register the waiter, then send.
    private func register(
        id: Int,
        method: String,
        payload: [String: HermesValue],
        continuation: CheckedContinuation<HermesValue, Error>
    ) async {
        pending[id] = Pending(method: method, continuation: continuation)
        do {
            try await send(payload)
        } catch {
            pending.removeValue(forKey: id)?.continuation.resume(throwing: error)
        }
    }

    /// Fire-and-forget notification.
    func notify(_ method: String, params: [String: HermesValue] = [:]) async throws {
        try await connect()
        var payload: [String: HermesValue] = [
            "jsonrpc": .string("2.0"),
            "method": .string(method),
        ]
        if !params.isEmpty {
            payload["params"] = .object(params)
        }
        try await send(payload)
    }

    private func send(_ payload: [String: HermesValue]) async throws {
        let data = try HermesCoding.encoder.encode(payload)
        guard let text = String(data: data, encoding: .utf8),
              let socket
        else { throw HermesError.transport("連線未建立") }
        try await socket.send(.string(text))
    }

    // MARK: Receiving

    private func receiveLoop(_ socket: URLSessionWebSocketTask) {
        Task { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                do {
                    let incoming = try await socket.receive()
                    let text: String?
                    switch incoming {
                    case .string(let value): text = value
                    case .data(let data): text = String(data: data, encoding: .utf8)
                    @unknown default: text = nil
                    }
                    if let text {
                        await self.handle(text)
                    }
                } catch {
                    await self.failAll(with: Self.describe(error))
                    return
                }
            }
        }
    }

    private func handle(_ text: String) async {
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }

        let params = root["params"] as? [String: Any] ?? [:]

        // A response to one of our calls.
        if let id = root["id"] as? Int {
            if let result = root["result"] {
                pending.removeValue(forKey: id)?.continuation.resume(returning: Self.toValue(result))
                return
            }
            if let error = root["error"] as? [String: Any] {
                let message = error["message"] as? String ?? "JSON-RPC 錯誤"
                let code = error["code"] as? Int ?? -32603
                pending.removeValue(forKey: id)?.continuation.resume(
                    throwing: HermesError.server(status: code, body: message)
                )
                return
            }
        }

        // A server request: the backend is asking the client something and the
        // turn blocks until we answer. Its id is a string.
        if let id = root["id"] as? String, let method = root["method"] as? String {
            let request = ServerRequest(
                id: id,
                method: method,
                params: params.mapValues(Self.toValue)
            )
            await deliver(request)
            return
        }

        guard let method = root["method"] as? String else { return }

        // Events all arrive as method "event" with a typed payload.
        if method == "event" {
            let type = params["type"] as? String ?? ""
            // A canonical gateway parks approvals and clarifies as events; the
            // rest of the app only knows server requests.
            if let prompt = Self.promptRequest(type: type, params: params) {
                await deliver(prompt)
                return
            }
            if let settled = Self.settledPromptID(type: type, params: params) {
                for continuation in settlementListeners.values {
                    continuation.yield(settled)
                }
                return
            }
            await emitEvent(params)
            return
        }

        // A few gateways send bare notifications; treat them as events too.
        var notification = params
        notification["type"] = method
        await emitEvent(notification)
    }

    /// The canonical form of an approval or clarify prompt, re-shaped into the
    /// server request the UI renders.
    static func promptRequest(type: String, params: [String: Any]) -> ServerRequest? {
        let method: String
        switch type {
        case "approval.request": method = "approval"
        case "clarify.request": method = "clarify"
        default: return nil
        }
        let payload = params["payload"] as? [String: Any] ?? params
        guard let promptID = payload["prompt_id"] as? String ?? payload["request_id"] as? String,
              !promptID.isEmpty
        else { return nil }
        var fields = payload.mapValues(toValue)
        fields["prompt_id"] = .string(promptID)
        return ServerRequest(id: promptID, method: method, params: fields, answersViaRPC: true)
    }

    /// The id of a prompt the backend withdrew (timeout, interrupt, another
    /// client answered it), so a parked card can be taken down.
    static func settledPromptID(type: String, params: [String: Any]) -> String? {
        guard type == "approval.settled" || type == "clarify.settled" || type == "request.cancel" else {
            return nil
        }
        let payload = params["payload"] as? [String: Any] ?? params
        return payload["prompt_id"] as? String ?? payload["request_id"] as? String
    }

    private func emitEvent(_ params: [String: Any]) async {
        guard let type = params["type"] as? String else { return }
        let payload = params["payload"] as? [String: Any] ?? params
        let sessionID = params["session_id"] as? String ?? ""
        // The gateway sends a number, but the same value travels through the
        // task table as text before it reaches the wire, so a string has to be
        // accepted too — a lost generation means every control verb is refused.
        let generation = Self.integer(params["execution_generation"])

        if type == "gateway.ready" {
            isCanonical = (payload["session_authority"] as? Bool) ?? false
            // Announcing capabilities is an RPC, and its answer can only arrive
            // through this receive loop. Awaiting it here would block the loop
            // forever — the gateway would never see `prompt.submit` and the
            // first turn would hang on "responding".
            Task { await self.announceCapabilities() }
            return
        }

        // A subagent frame is not a turn frame. It is routed to its own
        // channel before the turn mapping runs, so it is never dropped by
        // the mapper's unknown-type branch.
        if let subagentType = HermesSubagentEventType(rawValue: type) {
            // A frame without a session has no roster to land in, so it goes
            // nowhere — the desktop drops it at the same point
            // (apps/desktop/src/app/session/hooks/use-message-stream/gateway-event/tools.ts:254).
            let sid = sessionID.isEmpty ? Self.text(payload["session_id"]) : sessionID
            guard !sid.isEmpty else { return }
            let frame = HermesSubagentEvent(
                type: subagentType,
                sessionID: sid,
                payload: payload.mapValues(Self.toValue)
            )
            for continuation in subagentListeners.values {
                continuation.yield(frame)
            }
            return
        }

        let event = Self.mapEvent(type: type, payload: payload, sessionID: sessionID, generation: generation)
        guard let event else { return }
        for continuation in listeners.values {
            continuation.yield(event)
        }
    }

    private func announceCapabilities() async {
        // Without server_requests the backend fails every approval and
        // clarify for this client instead of stalling the agent.
        _ = try? await call("client.capabilities", params: ["server_requests": .bool(true)])
        _ = try? await call(
            "client.capabilities",
            params: [
                "client": .object([
                    "name": .string("Hermes iOS"),
                    "version": .string("1.0"),
                    "kind": .string("mobile"),
                ])
            ]
        )
    }

    private func deliver(_ request: ServerRequest) async {
        var handled = false
        for continuation in requestListeners.values {
            continuation.yield(request)
            handled = true
        }
        if !handled {
            // Answer so the backend does not block for its full deadline.
            await respondError(id: request.id, code: -32601, message: "no handler for server request: \(request.method)")
        }
    }

    /// Answer a server request with a result.
    func respond(id: String, result: [String: HermesValue]) async {
        var payload: [String: HermesValue] = [
            "jsonrpc": .string("2.0"),
            "id": .string(id),
            "result": .object(result),
        ]
        payload["jsonrpc"] = .string("2.0")
        try? await send(payload)
    }

    /// Decline a server request.
    func respondError(id: String, code: Int, message: String) async {
        let payload: [String: HermesValue] = [
            "jsonrpc": .string("2.0"),
            "id": .string(id),
            "error": .object([
                "code": .number(Double(code)),
                "message": .string(message),
            ]),
        ]
        try? await send(payload)
    }

    /// The gateway's roster of subagent runs for a session.
    ///
    /// The desktop polls this every five seconds as a safety net under the
    /// live events (apps/desktop/src/app/chat/composer/status-stack/use-subagent-snapshot.ts:59-72).
    func subagentList(sessionID: String) async throws -> HermesSubagentSnapshot {
        let result = try await call("subagent.list", params: ["session_id": .string(sessionID)])
        let fields = result.object ?? [:]
        return HermesSubagentSnapshot(
            subagents: fields["subagents"]?.array?.compactMap(HermesSubagent.object) ?? [],
            delegations: fields["delegations"]?.array?.compactMap(HermesSubagent.object) ?? []
        )
    }

    /// The branches the conversation's runs worked in.
    ///
    /// The desktop polls `session.worktrees` every ten seconds and shows the
    /// branch beside a run that has one
    /// (apps/desktop/src/app/chat/composer/status-stack/use-session-worktrees.ts).
    func sessionWorktrees(sessionID: String) async throws -> [String: String] {
        let result = try await call("session.worktrees", params: ["session_id": .string(sessionID)])
        let rows = result.object?["worktrees"]?.array ?? []
        var branches: [String: String] = [:]
        for row in rows {
            guard let fields = row.object else { continue }
            guard let branch = fields["branch"]?.string, !branch.isEmpty else { continue }
            guard let subagentID = fields["subagent_id"]?.string, !subagentID.isEmpty else { continue }
            branches[subagentID] = branch
        }
        return branches
    }

    // MARK: Heartbeat

    private func startHeartbeat() {
        heartbeatTask?.cancel()
        heartbeatTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.heartbeatInterval)
                guard let self else { return }
                _ = try? await self.call("gateway.ping")
            }
        }
    }

    private func failAll(with message: String) async {
        socket = nil
        heartbeatTask?.cancel()
        for pending in pending.values {
            pending.continuation.resume(throwing: HermesError.transport(message))
        }
        pending.removeAll()
        for continuation in listeners.values {
            continuation.yield(.error(message))
            continuation.finish()
        }
        listeners.removeAll()
        for continuation in requestListeners.values { continuation.finish() }
        requestListeners.removeAll()
        for continuation in subagentListeners.values { continuation.finish() }
        subagentListeners.removeAll()
    }

    // MARK: Streams

    /// The turn's event stream.
    func events() -> AsyncStream<HermesStreamEvent> {
        AsyncStream { continuation in
            let id = UUID()
            listeners[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeListener(id) }
            }
        }
    }

    /// The server's questions to the client (approval, clarify).
    func serverRequests() -> AsyncStream<ServerRequest> {
        AsyncStream { continuation in
            let id = UUID()
            requestListeners[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeRequestListener(id) }
            }
        }
    }

    /// Ids of prompts the backend settled on its own.
    func settlements() -> AsyncStream<String> {
        AsyncStream { continuation in
            let id = UUID()
            settlementListeners[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeSettlementListener(id) }
            }
        }
    }

    private func removeSettlementListener(_ id: UUID) {
        settlementListeners.removeValue(forKey: id)
    }

    /// The subagent frames of every session the socket carries.
    ///
    /// One stream is enough for the whole app: the frames carry the session
    /// they belong to, so the store can keep a roster per session. Subagent
    /// runs outlive the turn that spawned them, so this is subscribed once
    /// and not per turn.
    func subagentEvents() -> AsyncStream<HermesSubagentEvent> {
        AsyncStream { continuation in
            let id = UUID()
            subagentListeners[id] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeSubagentListener(id) }
            }
        }
    }

    private func removeSubagentListener(_ id: UUID) {
        subagentListeners.removeValue(forKey: id)
    }

    private func removeListener(_ id: UUID) {
        listeners.removeValue(forKey: id)
    }

    private func removeRequestListener(_ id: UUID) {
        requestListeners.removeValue(forKey: id)
    }

    // MARK: Event mapping

    /// The gateway's event types are the stable API. Unknown types are
    /// ignored, never fatal.
    static func mapEvent(
        type: String,
        payload: [String: Any],
        sessionID: String,
        generation: Int?
    ) -> HermesStreamEvent? {
        switch type {
        case "message.start":
            return .messageStart(
                sessionID: sessionID,
                messageID: Self.text(payload["turn_id"]),
                generation: generation
            )

        case "message.delta":
            // A null text is a segment boundary, not an empty chunk.
            guard let text = Self.eventText(payload) else { return nil }
            return .textDelta(
                messageID: Self.text(payload["turn_id"]),
                text: text,
                segment: payload["segment"] as? Int
            )

        case "message.interim":
            guard let text = Self.eventText(payload) else { return nil }
            return .interimText(messageID: Self.text(payload["turn_id"]), text: text)

        case "reasoning.delta", "thinking.delta":
            guard let text = Self.eventText(payload) else { return nil }
            return .reasoningDelta(messageID: Self.text(payload["turn_id"]), text: text)

        case "reasoning.available":
            guard let text = Self.eventText(payload) else { return nil }
            return .reasoningDelta(messageID: Self.text(payload["turn_id"]), text: text)

        case "tool.generating":
            return .toolGenerating(name: payload["name"] as? String ?? "tool")

        case "tool.start":
            guard let toolID = payload["tool_id"] as? String else { return nil }
            return .toolCallStart(
                id: toolID,
                name: payload["name"] as? String ?? "tool",
                arguments: (payload["args"] as? [String: Any])?.mapValues(Self.toValue)
            )

        case "tool.progress":
            guard let toolID = payload["tool_id"] as? String else { return nil }
            return .toolProgress(
                id: toolID,
                message: payload["message"] as? String ?? "",
                percent: payload["percent"] as? Double
            )

        case "tool.complete":
            guard let toolID = payload["tool_id"] as? String else { return nil }
            // The result is a string for most tools and a document for the
            // ones that answer with data; reading it as a string alone left
            // those rows blank. `summary` is the gateway's own one-liner and
            // is all some tools carry.
            let raw = payload["result_text"] ?? payload["result"]
            let summary = payload["summary"] as? String
            return .toolCallEnd(
                id: toolID,
                name: payload["name"] as? String ?? "tool",
                state: .succeeded,
                output: ToolOutput.text(raw) ?? summary,
                durationSeconds: payload["duration_s"] as? Double,
                isError: false,
                headline: ToolOutput.headline(raw) ?? summary
            )

        case "session.usage":
            return .usage(
                inputTokens: payload["input_tokens"] as? Int ?? 0,
                outputTokens: payload["output_tokens"] as? Int ?? 0,
                costUSD: payload["cost_usd"] as? Double
            )

        case "message.complete":
            // The turn ended, whatever its outcome: the status is complete,
            // error or interrupted. A failed turn explains itself in `text`,
            // and `error` is a plain string.
            let text = ToolOutput.text(payload["text"])
            let failure = Self.text(payload["error"])
            let reason = Self.text(payload["failure_reason"])
            let explanation = failure.isEmpty ? reason : failure
            return .completed(
                sessionID: sessionID,
                finalText: (text?.isEmpty == false) ? text : (explanation.isEmpty ? nil : explanation)
            )

        case "message.reaction":
            // The agent reacted to a message (tools/react_to_message_tool.py);
            // the event carries the row's full reaction list.
            guard let rowID = payload["row_id"] as? Int else { return nil }
            let parsed: [HermesReaction] = ((payload["reactions"] as? [[String: Any]]) ?? []).compactMap { item in
                guard let emoji = item["emoji"] as? String, !emoji.isEmpty else { return nil }
                return HermesReaction(
                    emoji: emoji,
                    author: item["author"] as? String ?? "agent",
                    at: item["at"] as? Double
                )
            }
            return .reaction(rowID: rowID, reactions: parsed, role: payload["role"] as? String ?? "")

        case "error":
            return .error(payload["message"] as? String ?? "未知錯誤")

        case "todo.updated":
            return .todosUpdated

        case "session.info":
            return .sessionInfo(
                generation: generation,
                yolo: payload["yolo"] as? Bool,
                approvalMode: payload["approval_mode"] as? String,
                sessionID: payload["stored_session_id"] as? String,
                model: payload["model"] as? String,
                provider: payload["provider"] as? String,
                reasoningEffort: payload["reasoning_effort"] as? String,
                reasoningEffortWire: payload["reasoning_effort_wire"] as? String
            )

        default:
            return nil
        }
    }

    static func toValue(_ any: Any) -> HermesValue {
        switch any {
        case let v as String: return .string(v)
        case let v as Bool: return .bool(v)
        case let v as NSNumber:
            return CFGetTypeID(v) == CFBooleanGetTypeID() ? .bool(v.boolValue) : .number(v.doubleValue)
        // The dictionary case comes first on purpose: Swift's arrays are
        // covariant, so `[String: Any]` also casts to `[Any]` and the object
        // would be swallowed by the array case — every RPC answer read as a
        // list, and the caller looking for `.object` got nothing.
        case let v as [String: Any]: return .object(v.mapValues(toValue))
        case let v as [Any]: return .array(v.map(toValue))
        default: return .null
        }
    }

    static func describe(_ error: Error) -> String {
        if let hermesError = error as? HermesError {
            return hermesError.errorDescription ?? "未知錯誤"
        }
        return error.localizedDescription
    }

    /// The text of a stream event.
    ///
    /// The gateway publishes `{"text": ...}`, but its own reader also accepts
    /// `delta` and `content`, so a deployment that sends either of those must
    /// still render. A missing text means a missing reply on screen.
    static func eventText(_ payload: [String: Any]) -> String? {
        for key in ["text", "delta", "content"] {
            if let value = payload[key] as? String { return value }
        }
        return nil
    }

    /// A number the gateway may send as a number or as its text spelling.
    static func integer(_ any: Any?) -> Int? {
        switch any {
        case let value as Int: return value
        case let value as NSNumber: return value.intValue
        case let value as String: return Int(value)
        default: return nil
        }
    }

    /// A string the gateway may send as a string or as a number.
    static func text(_ any: Any?) -> String {
        switch any {
        case let value as String: return value
        case let value as NSNumber: return value.stringValue
        default: return ""
        }
    }
}
