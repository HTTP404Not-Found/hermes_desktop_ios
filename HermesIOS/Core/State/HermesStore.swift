import Foundation
import Observation
import SwiftUI

/// Single source of truth for everything the UI shows.
@MainActor
@Observable
final class HermesStore {

    enum ConnectionState: Equatable {
        case unconfigured
        case connecting
        case connected
        /// The gateway is up but wants a sign-in; no scoped call will work
        /// until the user completes it.
        case needsSignIn(String)

        var needsSignIn: Bool {
            if case .needsSignIn = self { return true }
            return false
        }
        case failed(String)

        var isConnected: Bool { self == .connected }
    }

    // Connection
    private(set) var connection: ConnectionState = .unconfigured
    /// Whether the gateway's WebSocket is up. The HTTP connection can be fine
    /// while the socket is not, and the chat screen needs both.
    private(set) var isSocketConnected = false
    private(set) var lastError: String?
    private(set) var serverStatus: StatusResponse?
    private(set) var lanAddress: String?

    // Data
    private(set) var sessions: [SessionInfo] = []
    private(set) var turns: [HermesTurn] = []
    private(set) var skills: [SkillInfo] = []
    private(set) var toolsets: [ToolsetInfo] = []
    private(set) var mcpServers: [McpServerSummary] = []
    private(set) var profiles: [ProfileInfo] = []
    private(set) var cronJobs: [CronJob] = []
    private(set) var messagingPlatforms: [MessagingPlatformInfo] = []
    private(set) var webhooks: WebhooksResponse?
    private(set) var modelInfo: ModelInfoResponse?
    private(set) var modelProviders: [ModelOptionProvider] = []
    private(set) var config: HermesConfig?
    private(set) var curator: CuratorStatus?
    private(set) var memory: MemoryStatus?
    private(set) var usage = HermesUsage()
    private(set) var previewArtifacts: [PreviewArtifact] = []

    // Conversation
    var currentSessionID: String?
    private(set) var isStreaming = false
    private(set) var activeToolCalls: [HermesToolCall] = []
    private(set) var pendingReasoning = ""
    /// The tool the model is still emitting a call for.
    private(set) var pendingToolName: String?
    /// The generation fence the gateway demands on every control verb.
    private(set) var executionGenerations: [String: Int] = [:]
    /// The approvals and clarifies the gateway is blocked on.
    private(set) var pendingPrompts: [HermesGatewaySocket.ServerRequest] = []
    var selectedModelID: String?
    var draft = ""

    // Loading
    private(set) var isLoadingSessions = false
    private(set) var isLoadingCapabilities = false

    /// The sign-in state for a gateway that requires one.
    let auth = HermesAuth()

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private let socket = HermesGatewaySocket()
    /// The URL the credential was issued for, so a 401 can be renewed against
    /// the same origin without the caller passing settings around.
    @ObservationIgnored private var activeBaseURL: URL?
    /// The deployment token the connection was made with, if any.
    @ObservationIgnored private var deploymentToken = ""
    @ObservationIgnored private var isRecoveringSession = false
    @ObservationIgnored private var lastRecoveryAttempt: Date?
    @ObservationIgnored private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var promptTask: Task<Void, Never>?
    @ObservationIgnored private var settlementTask: Task<Void, Never>?

    struct HermesUsage: Hashable {
        var inputTokens = 0
        var outputTokens = 0
        var costUSD: Double = 0
        var totalTokens: Int { inputTokens + outputTokens }
    }

    // MARK: - Lifecycle

    func configure(with settings: AppSettings) async {
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
        await socket.configure(baseURL: settings.normalizedServerURL, token: settings.apiKey)
        activeBaseURL = settings.normalizedServerURL
        deploymentToken = settings.apiKey
        guard settings.hasCredentials else {
            connection = .unconfigured
            return
        }
        if case .connected = connection {
            return
        }
        connection = .connecting
        // The prompt listeners must be in place before the socket carries a
        // turn, or an approval raised in the first seconds has nowhere to land.
        listenForPrompts()
        do {
            let status = try await client.status()
            serverStatus = status

            // A gated gateway answers `/api/status` publicly and refuses every
            // scoped call until the user signs in.
            if status.authRequired == true && !auth.isSignedIn {
                connection = .needsSignIn(
                    status.authProviders?.first.map { "這個伺服器需要登入（\($0)）。" }
                        ?? "這個伺服器需要登入。"
                )
                return
            }
            await applyCredential(with: settings)

            if let webAccess = try? await client.webAccessStatus() {
                lanAddress = webAccess.lanAddress
            }
            connection = .connected
            // The desktop keeps the socket open from the start so a resumed
            // session's pending prompts arrive without a first message.
            try? await socket.connect()
            isSocketConnected = await socket.isConnected
            await loadAll()
        } catch {
            connection = .failed(Self.describe(error))
            lastError = Self.describe(error)
        }
    }

    /// Point the client and the socket at whichever credential this gateway
    /// accepts: a signed-in bearer (gated deployments) or a deployment token.
    func applyCredential(with settings: AppSettings) async {
        guard let baseURL = settings.normalizedServerURL else { return }
        if auth.isSignedIn {
            let bearer = await auth.accessToken(baseURL: baseURL)
            await HermesCredential.shared.set(bearer)
            await client.setBearerToken(bearer)
            await socket.setTicketProvider { [weak auth] in
                guard let auth else { return nil }
                return try? await auth.webSocketTicket(baseURL: baseURL)
            }
            return
        }
        await HermesCredential.shared.set(nil)
        await client.setBearerToken(nil)
        await socket.setTicketProvider(nil)
    }

    /// Drop the stored tokens and return to the sign-in screen. Without this
    /// the only way out of a signed-in session was deleting the app.
    func signOutSession() async {
        auth.signOut()
        await HermesCredential.shared.set(nil)
        await client.setBearerToken(nil)
        await socket.setTicketProvider(nil)
        await socket.disconnect()
        connection = .needsSignIn("已登出，請重新登入。")
    }

    /// Finish the sign-in and load everything the tabs need.
    func completeSignIn(with settings: AppSettings) async {
        activeBaseURL = settings.normalizedServerURL
        await applyCredential(with: settings)
        guard let baseURL = settings.normalizedServerURL,
              let bearer = await auth.accessToken(baseURL: baseURL)
        else { return }
        await client.setBearerToken(bearer)
        do {
            let status = try await client.status()
            serverStatus = status
            connection = .connected
            try? await socket.connect()
            await loadAll()
        } catch {
            connection = .failed(Self.describe(error))
            lastError = Self.describe(error)
        }
    }

    private func listenForPrompts() {
        promptTask?.cancel()
        settlementTask?.cancel()
        promptTask = Task { [weak self] in
            guard let self else { return }
            for await request in await socket.serverRequests() {
                guard !Task.isCancelled else { return }
                if !pendingPrompts.contains(where: { $0.id == request.id }) {
                    pendingPrompts.append(request)
                }
            }
        }
        settlementTask = Task { [weak self] in
            guard let self else { return }
            for await promptID in await socket.settlements() {
                guard !Task.isCancelled else { return }
                pendingPrompts.removeAll { $0.id == promptID }
            }
        }
    }

    func loadAll() async {
        async let s: Void = loadSessions()
        async let c: Void = loadCapabilities()
        async let m: Void = loadModelInfo()
        async let p: Void = loadProfiles()
        async let r: Void = loadRoutines()
        async let g: Void = loadMessaging()
        async let cfg: Void = loadConfig()
        _ = await (s, c, m, p, r, g, cfg)
    }

    // MARK: - Sessions

    func loadSessions() async {
        isLoadingSessions = true
        defer { isLoadingSessions = false }
        do {
            let page = try await client.sessions(limit: 60)
            sessions = page.sessions ?? []
        } catch {
            lastError = Self.describe(error)
        }
    }

    func openSession(_ session: SessionInfo) async {
        currentSessionID = session.id
        do {
            let response = try await client.sessionMessages(id: session.id, limit: 200)
            turns = HermesTurn.transcript(from: response.messages ?? [])
        } catch {
            lastError = Self.describe(error)
            turns = []
        }
    }

    func deleteSession(_ session: SessionInfo) async {
        do {
            try await client.deleteSession(id: session.id)
            sessions.removeAll { $0.id == session.id }
            if currentSessionID == session.id {
                currentSessionID = nil
                turns = []
            }
        } catch {
            lastError = Self.describe(error)
        }
    }

    func setPinned(_ session: SessionInfo, pinned: Bool) async {
        do {
            try await client.mutateSession(id: session.id, body: ["pinned": .bool(pinned)])
            if let index = sessions.firstIndex(where: { $0.id == session.id }) {
                sessions[index].pinned = pinned
            }
        } catch {
            lastError = Self.describe(error)
        }
    }

    func setArchived(_ session: SessionInfo, archived: Bool) async {
        do {
            try await client.mutateSession(id: session.id, body: ["archived": .bool(archived)])
            sessions.removeAll { $0.id == session.id }
        } catch {
            lastError = Self.describe(error)
        }
    }

    func search(_ query: String) async -> [SessionSearchResult] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return (try? await client.searchSessions(query: query)) ?? []
    }

    // MARK: - Messaging

    /// Send a turn. The gateway's own rules apply: the socket must be
    /// attached to the session first, the submit is idempotent on
    /// `submission_id`, and completion arrives as an event rather than as the
    /// RPC's return.
    func send(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isStreaming else { return }

        let sessionID = currentSessionID ?? UUID().uuidString
        currentSessionID = sessionID

        var userTurn = HermesTurn(id: UUID().uuidString, role: .user)
        userTurn.text = trimmed
        turns.append(userTurn)

        let assistant = HermesTurn(id: UUID().uuidString, role: .assistant)
        turns.append(assistant)
        draft = ""

        isStreaming = true
        activeToolCalls = []
        pendingReasoning = ""

        streamTask = Task { [weak self] in
            guard let self else { return }
            await self.runTurn(sessionID: sessionID, text: trimmed, turnID: assistant.id)
            await self.loadSessions()
        }
    }

    private func runTurn(sessionID: String, text: String, turnID: String) async {
        let events = await socket.events()

        // The gateway refuses session verbs unless this socket is attached to
        // the session. Resuming with the history omitted is the attach.
        if let snapshot = try? await socket.call(
            "session.resume",
            params: [
                "session_id": .string(sessionID),
                "defer_history": .bool(true),
                "omit_messages": .bool(true),
            ]
        ) {
            if case .object(let fields) = snapshot,
               let generation = fields["execution_generation"]?.number {
                executionGenerations[sessionID] = Int(generation)
            }
        }

        // The submit is admitted, not completed: its receipt comes back
        // quickly, while the turn itself streams.
        let submitTask = Task { [socket] in
            _ = try? await socket.call(
                "prompt.submit",
                params: [
                    "session_id": .string(sessionID),
                    "text": .string(text),
                    "submission_id": .string(UUID().uuidString),
                ]
            )
        }

        for await event in events {
            apply(event, turnID: turnID)
            switch event {
            case .completed, .error:
                submitTask.cancel()
                finishTurn(turnID: turnID)
                return
            default:
                continue
            }
        }

        submitTask.cancel()
        finishTurn(turnID: turnID)
    }

    private func finishTurn(turnID: String) {
        isStreaming = false
        activeToolCalls = []
        pendingReasoning = ""
        if let index = turns.firstIndex(where: { $0.id == turnID }) {
            turns[index].isStreaming = false
        }
    }

    func cancelStreaming() {
        streamTask?.cancel()
        streamTask = nil
        Task { await socket.cancel() }
        isStreaming = false
        activeToolCalls = []
        pendingReasoning = ""
        for index in turns.indices {
            turns[index].isStreaming = false
        }
    }

    /// Stop the running turn on the gateway (the desktop's Stop button).
    func interruptTurn() async {
        guard let sessionID = currentSessionID else { return }
        let generation = executionGenerations[sessionID]
        var params: [String: HermesValue] = ["session_id": .string(sessionID)]
        if let generation {
            params["execution_generation"] = .number(Double(generation))
        }
        _ = try? await socket.call("session.interrupt", params: params)
        cancelStreaming()
    }

    /// Answer an approval the gateway raised. `choice` is one of `once`,
    /// `session`, `always`, `deny`.
    func answerApproval(promptID: String, choice: String, reason: String? = nil) async {
        guard let request = pendingPrompts.first(where: { $0.id == promptID }) else { return }
        pendingPrompts.removeAll { $0.id == promptID }

        if request.answersViaRPC {
            var params: [String: HermesValue] = [
                "session_id": request.params["session_id"] ?? .string(""),
                "prompt_id": .string(promptID),
                "choice": .string(choice),
            ]
            if let generation = generation(for: request) {
                params["execution_generation"] = .number(Double(generation))
            }
            _ = try? await socket.call("approval.respond", params: params)
            return
        }

        var result: [String: HermesValue] = ["choice": .string(choice)]
        if let reason, !reason.isEmpty { result["reason"] = .string(reason) }
        await socket.respond(id: request.id, result: result)
    }

    /// Answer a clarify: one `clarify.lock` per question, in order, because the
    /// last lock is the one that unblocks the turn.
    func answerClarify(promptID: String, answers: [String: String]) async {
        guard let request = pendingPrompts.first(where: { $0.id == promptID }) else { return }
        pendingPrompts.removeAll { $0.id == promptID }

        for question in questions(of: request) {
            _ = try? await socket.call(
                "clarify.lock",
                params: [
                    "request_id": .string(promptID),
                    "question_id": .string(question.id),
                    "answer": .string(answers[question.id] ?? ""),
                ]
            )
        }

        // A canonical prompt is also fenced on the generation; the lock path
        // above resolves a live server request on its own.
        if request.answersViaRPC {
            var params: [String: HermesValue] = [
                "session_id": request.params["session_id"] ?? .string(""),
                "prompt_id": .string(promptID),
                "answer": .string(answers.values.first ?? ""),
            ]
            if let generation = generation(for: request) {
                params["execution_generation"] = .number(Double(generation))
            }
            _ = try? await socket.call("clarify.respond", params: params)
        }
    }

    /// The questions a clarify prompt carries, in the gateway's order.
    func questions(of request: HermesGatewaySocket.ServerRequest) -> [(id: String, prompt: String, choices: [String])] {
        guard let raw = request.params["questions"]?.array else { return [] }
        return raw.compactMap { item in
            guard let fields = item.object,
                  let qid = fields["qid"]?.string,
                  let prompt = fields["question"]?.string
            else { return nil }
            let choices = fields["choices"]?.array?.compactMap(\.string) ?? []
            return (id: qid, prompt: prompt, choices: choices)
        }
    }

    private func generation(for request: HermesGatewaySocket.ServerRequest) -> Int? {
        if let sessionID = request.params["session_id"]?.string, let known = executionGenerations[sessionID] {
            return known
        }
        return request.params["execution_generation"]?.number.map(Int.init)
    }

    private func apply(_ event: HermesStreamEvent, turnID: String) {
        guard let index = turns.firstIndex(where: { $0.id == turnID }) else { return }

        switch event {
        case .messageStart(let sessionID, _, let generation):
            if let generation {
                executionGenerations[sessionID] = generation
            }
            // The turn keeps the id it was created with: every later delta is
            // looked up by it, so adopting the gateway's `turn_id` here would
            // orphan the rest of the stream and the bubble would stay empty.

        case .textDelta(_, let text, _):
            turns[index].text += text

        case .interimText(_, let text):
            // An interim comment seals the current segment as its own bubble.
            turns[index].text += text
            turns[index].text += "\n\n"

        case .reasoningDelta(_, let text):
            pendingReasoning += text
            turns[index].reasoning = pendingReasoning

        case .toolGenerating(let name):
            pendingToolName = name

        case .toolCallStart(let id, let name, let arguments):
            let call = HermesToolCall(
                id: id, name: name, arguments: arguments,
                state: .running, startedAt: Date(), finishedAt: nil
            )
            activeToolCalls.append(call)
            turns[index].toolCalls.append(call)

        case .toolProgress(let id, let message, _):
            if let callIndex = activeToolCalls.firstIndex(where: { $0.id == id }) {
                activeToolCalls[callIndex].state = .running
            }
            if let callIndex = turns[index].toolCalls.firstIndex(where: { $0.id == id }) {
                turns[index].toolCalls[callIndex].state = .running
            }

        case .toolCallEnd(let id, let name, let state, let output, let durationSeconds, let isError):
            let finished = Date()
            if let callIndex = activeToolCalls.firstIndex(where: { $0.id == id }) {
                activeToolCalls[callIndex].state = state
                activeToolCalls[callIndex].finishedAt = finished
            }
            if let callIndex = turns[index].toolCalls.firstIndex(where: { $0.id == id }) {
                turns[index].toolCalls[callIndex].state = state
                turns[index].toolCalls[callIndex].finishedAt = finished
            } else {
                turns[index].toolCalls.append(
                    HermesToolCall(
                        id: id, name: name, arguments: nil,
                        state: state, startedAt: nil, finishedAt: finished
                    )
                )
            }
            turns[index].toolResults[id] = HermesToolResult(
                toolCallID: id,
                output: output ?? "",
                isError: isError,
                preview: output?.prefix(240).description,
                duration: durationSeconds
            )

        case .usage(let input, let output, let cost):
            usage.inputTokens += input
            usage.outputTokens += output
            usage.costUSD += cost ?? 0

        case .todosUpdated:
            break

        case .sessionInfo(let generation):
            if let generation, let sessionID = currentSessionID {
                executionGenerations[sessionID] = generation
            }

        case .error(let message):
            lastError = message

        case .completed:
            break
        }
    }

    // MARK: - Other resources

    /// A scoped call came back 401. The credential belongs to the user, so this
    /// never deletes it: one refresh is attempted, and if that is refused the
    /// reason is left on screen. The old behaviour — signing out on the first
    /// 401 — is what made a working sign-in look like "the token never saved".
    private func note(_ error: Error) async {
        guard case .unauthorized = (error as? HermesError) else {
            lastError = Self.describe(error)
            return
        }
        guard auth.isSignedIn else {
            // No browser session — but the deployment token may still be the
            // credential, and one refused endpoint must not throw the whole
            // app back to the sign-in screen. Only a request that carried no
            // credential at all means the session is really over.
            guard await hasCredential() else {
                lastError = "這個伺服器要求登入，目前的請求沒有帶任何憑證。"
                connection = .needsSignIn("這個伺服器需要登入。")
                return
            }
            lastError = "這個伺服器拒絕了目前的憑證（401）。請到設定 → 連線檢查位址與金鑰。"
            return
        }
        lastError = "伺服器拒絕了目前的工作階段（401），正在嘗試續期。"
        Task { await recoverSession() }
    }

    /// Is there any credential at all — a browser session or a deployment
    /// token? A refusal only ends the session when there was none.
    private func hasCredential() async -> Bool {
        if auth.isSignedIn { return true }
        if await HermesCredential.shared.current() != nil { return true }
        return !deploymentToken.isEmpty
    }

    /// Ask the gateway for a fresh bearer once per session, then carry on. It
    /// is throttled so a gateway that refuses everything cannot turn the tab
    /// refresh into a refresh storm.
    private func recoverSession() async {
        guard let baseURL = activeBaseURL, !isRecoveringSession else { return }
        if let last = lastRecoveryAttempt, Date().timeIntervalSince(last) < 20 { return }
        isRecoveringSession = true
        lastRecoveryAttempt = Date()
        defer { isRecoveringSession = false }

        guard let bearer = await auth.renew(baseURL: baseURL) else {
            let refusal = await client.lastRefusalDetail
            let detail = auth.lastFailureDetail ?? refusal
            if auth.isSignedIn {
                // A transient failure (the provider was unreachable) must not
                // cost the session; the tabs keep whatever they already have.
                lastError = "工作階段被拒絕，續期暫時失敗。"
                    + (detail.map { "（\($0.prefix(160))）" } ?? "")
                return
            }
            // The refresh token itself was rejected: nothing on this device can
            // be made to work again, so the sign-in screen is the honest answer.
            let hint = "登入已失效，請重新登入。"
            lastError = hint + (detail.map { "（\($0.prefix(160))）" } ?? "")
            connection = .needsSignIn(hint)
            return
        }
        // The renewed bearer has to reach every client, not just this one: the
        // capability and settings screens carry their own, and a refresh that
        // only updates the shared client would leave them on the expired token
        // and 401 again — the same symptom as never having signed in.
        await HermesCredential.shared.set(bearer)
        await client.setBearerToken(bearer)
        await socket.setTicketProvider { [weak auth] in
            guard let auth else { return nil }
            return try? await auth.webSocketTicket(baseURL: baseURL)
        }
        lastError = nil
        try? await socket.connect()
        await loadAll()
    }


    func loadCapabilities() async {
        isLoadingCapabilities = true
        defer { isLoadingCapabilities = false }
        async let s: [SkillInfo]? = try? await client.skills()
        async let t: [ToolsetInfo]? = try? await client.toolsets()
        async let m: [McpServerSummary]? = try? await client.mcpServers()
        let (skills, toolsets, mcp) = await (s, t, m)
        if let skills { self.skills = skills }
        if let toolsets { self.toolsets = toolsets }
        if let mcp { self.mcpServers = mcp }
        // A refusal on all three is a session problem, not three empty lists.
        if skills == nil, toolsets == nil, mcp == nil {
            if let error = await client.lastError { await note(error) }
        }
    }

    func loadModelInfo() async {
        modelInfo = try? await client.modelInfo()
        if let options = try? await client.modelOptions() {
            modelProviders = options.providers ?? []
            if selectedModelID == nil {
                selectedModelID = options.model
            }
        }
    }

    /// Switch the model the gateway runs the next turn with.
    func selectModel(provider: String, model: String) async {
        selectedModelID = model
        do {
            try await client.setModel(provider: provider, model: model)
            modelInfo = try? await client.modelInfo()
        } catch {
            lastError = Self.describe(error)
        }
    }

    func loadProfiles() async {
        do { profiles = try await client.profiles() } catch { await note(error) }
    }

    func loadRoutines() async {
        do { cronJobs = try await client.cronJobs() } catch { await note(error) }
    }

    func loadMessaging() async {
        do { messagingPlatforms = try await client.messagingPlatforms() } catch { await note(error) }
        do { webhooks = try await client.webhooks() } catch { await note(error) }
    }

    func loadConfig() async {
        do { config = try await client.config() } catch { await note(error) }
        do { curator = try await client.curatorStatus() } catch { await note(error) }
        do { memory = try await client.memoryStatus() } catch { await note(error) }
    }

    func setSkillEnabled(_ skill: SkillInfo, enabled: Bool) async {
        do {
            try await client.setSkillEnabled(name: skill.name, enabled: enabled)
            if let index = skills.firstIndex(where: { $0.name == skill.name }) {
                skills[index].enabled = enabled
            }
        } catch {
            lastError = Self.describe(error)
        }
    }

    func setToolsetEnabled(_ toolset: ToolsetInfo, enabled: Bool) async {
        do {
            try await client.setToolsetEnabled(name: toolset.name, enabled: enabled)
            if let index = toolsets.firstIndex(where: { $0.name == toolset.name }) {
                toolsets[index].enabled = enabled
            }
        } catch {
            lastError = Self.describe(error)
        }
    }

    func setMcpServerEnabled(_ server: McpServerSummary, enabled: Bool) async {
        do {
            try await client.setMcpServerEnabled(name: server.name, enabled: enabled)
            if let index = mcpServers.firstIndex(where: { $0.id == server.id }) {
                mcpServers[index].enabled = enabled
            }
        } catch {
            lastError = Self.describe(error)
        }
    }

    func clearError() {
        lastError = nil
    }

    static func describe(_ error: Error) -> String {
        if let hermesError = error as? HermesError {
            return hermesError.errorDescription ?? "未知錯誤"
        }
        return error.localizedDescription
    }
}
