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
    /// The durable session key: what REST and `session.resume` address.
    var currentSessionID: String?
    /// The id the gateway's live session answers to. `session.create` and
    /// `session.resume` hand it back, and every session-scoped RPC takes it —
    /// the stored key is refused with 4001.
    private(set) var runtimeSessionID: String?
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
    /// Images the user attached to the next message. They stay on the phone
    /// until the turn is sent.
    var pendingImages: [PendingImage] = []
    /// Workspace files the user attached to the next message.
    var pendingFiles: [String] = []

    // Loading
    private(set) var isLoadingSessions = false
    private(set) var isLoadingCapabilities = false
    /// How many conversations the list holds.
    ///
    /// The desktop keeps a window on the list and grows it as the reader
    /// reaches the end (apps/desktop/src/store/layout.ts,
    /// `SIDEBAR_SESSIONS_PAGE_SIZE`).
    @ObservationIgnored private var sessionsLimit = HermesStore.sessionsPageSize
    /// How many conversations one page holds.
    static let sessionsPageSize = 50
    /// The conversations the sessions screen shows when it covers every
    /// profile, or only the archived ones.
    ///
    /// The desktop's archived view is its own store
    /// (apps/desktop/src/store/sidebar-archive.ts) and the sidebar's recents
    /// do not change when it is opened. The phone keeps the same split:
    /// `sessions` is the profile the gateway is serving — the chat drawer,
    /// the session picker and the chat all read it — and this is the wider
    /// list the sessions screen reads on its own.
    private(set) var scopedSessions: [SessionInfo] = []
    /// How many conversations the wider list holds.
    @ObservationIgnored private var scopedSessionsLimit = HermesStore.sessionsPageSize

    // Subagents
    /// The subagent roster of every session that has one.
    ///
    /// The desktop keeps one roster per session
    /// (`store/subagents.ts`, `$subagentsBySession`) so a roster outlives the
    /// turn that spawned it and a switch between sessions shows the right
    /// runs. The phone keeps the same shape.
    private(set) var subagentRosters: [String: HermesSubagentRoster] = [:]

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
    @ObservationIgnored private var subagentTask: Task<Void, Never>?
    @ObservationIgnored private var subagentPollTask: Task<Void, Never>?
    /// Counts the subagent subscriptions, so an old one knows it no longer
    /// owns the slot when the socket drops and reconnects.
    @ObservationIgnored private var subagentGeneration = 0
    /// The branch each run worked in, keyed by session, then by the run's id.
    ///
    /// The desktop keeps these per session
    /// (apps/desktop/src/store/session-worktrees.ts) and shows the branch
    /// beside the run that has one.
    private(set) var subagentBranches: [String: [String: String]] = [:]
    @ObservationIgnored private var promptTask: Task<Void, Never>?
    @ObservationIgnored private var settlementTask: Task<Void, Never>?

    struct HermesUsage: Hashable {
        var inputTokens = 0
        var outputTokens = 0
        var costUSD: Double = 0
        var totalTokens: Int { inputTokens + outputTokens }
    }

    // MARK: - Subagents

    /// The roster of the session that is on screen.
    func subagentRoster(for sessionID: String?) -> HermesSubagentRoster {
        guard let sessionID else { return HermesSubagentRoster() }
        return subagentRosters[sessionID] ?? HermesSubagentRoster()
    }

    /// Subscribe to the gateway's subagent frames.
    ///
    /// The frames arrive on their own channel: a subagent can outlive the turn
    /// that spawned it, so they cannot ride the turn's event stream. The
    /// desktop subscribes once per session.
    func listenForSubagents() {
        guard subagentTask == nil else { return }
        subagentGeneration &+= 1
        let generation = subagentGeneration
        subagentTask = Task { [weak self] in
            guard let self else { return }
            let frames = await socket.subagentEvents()
            for await frame in frames {
                guard !Task.isCancelled else { return }
                apply(frame)
            }
            // The socket finished the stream — it dropped or failed. This
            // subscription hands the slot back so a later reconnect can take
            // it. A newer subscription owns it now, and this one steps aside.
            guard self.subagentGeneration == generation else { return }
            self.subagentTask = nil
        }
    }

    /// Take a fresh subscription when the slot is free.
    ///
    /// The socket finishes the subagent stream when it drops, and every RPC
    /// reconnects it — so the roster poll below notices the empty slot and
    /// takes a new subscription on the socket that is up now. Without this
    /// the shelf would stay empty for the rest of the session after a single
    /// dropped connection.
    private func resumeSubagentsIfNeeded() {
        guard subagentTask == nil else { return }
        subagentGeneration &+= 1
        listenForSubagents()
    }

    /// Start the subscription and the roster poll from scratch.
    private func restartSubagents() {
        subagentGeneration &+= 1
        subagentTask?.cancel()
        subagentTask = nil
        listenForSubagents()
        startSubagentPolling()
    }

    /// Poll the roster as a safety net under the live frames.
    ///
    /// The desktop polls every five seconds
    /// (apps/desktop/src/app/chat/composer/status-stack/use-subagent-snapshot.ts:75)
    /// so a run that started on another surface, or a frame the socket
    /// missed, still shows up.
    private func startSubagentPolling() {
        subagentPollTask?.cancel()
        subagentPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard !Task.isCancelled else { return }
                await self?.refreshSubagents()
            }
        }
    }

    /// Fold one subagent frame into its session's roster.
    private func apply(_ frame: HermesSubagentEvent) {
        var roster = subagentRosters[frame.sessionID] ?? HermesSubagentRoster()
        guard roster.apply(frame) else { return }
        subagentRosters[frame.sessionID] = roster
    }

    /// Ask the gateway for the session's roster.
    ///
    /// The live frames are the primary source; the snapshot is the safety net
    /// that catches a run the socket missed. The desktop polls it every five
    /// seconds.
    func refreshSubagents() async {
        guard let sessionID = runtimeSessionID ?? currentSessionID else { return }
        guard let snapshot = try? await socket.subagentList(sessionID: sessionID) else { return }
        // That call reconnects a socket that had dropped. The subagent stream
        // died with the old one, so take a new subscription on the socket
        // that is up now — otherwise the live frames would stay lost for the
        // rest of the session.
        resumeSubagentsIfNeeded()
        // The branch each run worked in. The desktop polls it on its own
        // clock; here it rides along with the roster poll.
        if let branches = try? await socket.sessionWorktrees(sessionID: sessionID) {
            subagentBranches[sessionID] = branches
        }
        var roster = subagentRosters[sessionID] ?? HermesSubagentRoster()
        guard roster.reconcile(children: snapshot.subagents, failedDelegations: snapshot.delegations) else { return }
        subagentRosters[sessionID] = roster
    }

    /// The tail of a subagent's own transcript.
    ///
    /// The desktop asks for it over the `subagent.tail` RPC and shows the last
    /// 16 KB.
    func subagentTranscript(_ subagentID: String, sessionID: String) async -> (text: String, truncated: Bool)? {
        guard let result = try? await socket.call(
            "subagent.tail",
            params: ["session_id": .string(sessionID), "subagent_id": .string(subagentID)]
        ) else { return nil }
        guard let fields = result.object, fields["available"]?.bool == true else { return nil }
        let text = fields["text"]?.string ?? ""
        let truncated = fields["truncated"]?.bool ?? false
        return (String(text.suffix(16384)), truncated)
    }

    /// Send a subagent a direction while it works.
    ///
    /// The desktop queues the steer and says so; a refused request is
    /// reported, never assumed to have landed.
    @discardableResult
    func steerSubagent(_ subagentID: String, text: String, sessionID: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let result = try? await socket.call(
            "subagent.steer",
            params: [
                "session_id": .string(sessionID),
                "subagent_id": .string(subagentID),
                "text": .string(trimmed),
            ]
        ) else { return false }
        return result.object?["status"]?.string == "queued"
    }

    /// Stop a running subagent.
    @discardableResult
    func interruptSubagent(_ subagentID: String, sessionID: String) async -> Bool {
        guard let result = try? await socket.call(
            "subagent.interrupt",
            params: [
                "session_id": .string(sessionID),
                "subagent_id": .string(subagentID),
            ]
        ) else { return false }
        return result.object?["found"]?.bool == true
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
            // The subagent frames arrive on their own channel; the roster
            // poll below is the safety net that catches a run the socket
            // missed.
            restartSubagents()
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
            restartSubagents()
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

    /// What the conversation list covers.
    ///
    /// The desktop's sidebar shows the profile the gateway is serving, and
    /// its archived view reaches every profile
    /// (apps/desktop/src/store/sidebar-archive.ts) — the unified list is
    /// what makes both reachable from a phone.
    enum SessionScope: String, CaseIterable, Identifiable {
        /// The profile the gateway is serving.
        case active
        /// Every profile on the machine.
        case all
        /// The archived conversations, across every profile.
        case archived

        var id: String { rawValue }

        var title: String {
            switch self {
            case .active: return "目前設定檔"
            case .all: return "全部設定檔"
            case .archived: return "已封存"
            }
        }

        /// What the gateway is asked for: the archived ones, or the rest.
        var archived: String {
            self == .archived ? "only" : "exclude"
        }

        /// Whether the list has to come from the unified route.
        var isUnified: Bool { self != .active }
    }

    /// What the conversation list covers.
    var sessionScope: SessionScope = .active

    func loadSessions() async {
        isLoadingSessions = true
        defer { isLoadingSessions = false }
        do {
            // The profile the gateway is serving. The chat drawer, the
            // session picker and the chat itself read this one, so it never
            // changes shape.
            let page = try await client.sessions(limit: sessionsLimit)
            sessions = page.sessions ?? []

            // The sessions screen can also cover every profile, or only the
            // archived conversations. That list comes from the unified
            // route (/api/profiles/sessions), which reads every profile's
            // store in one request.
            if sessionScope.isUnified {
                let unified = try await client.allProfileSessions(
                    limit: scopedSessionsLimit,
                    archived: sessionScope.archived,
                    profile: "all"
                )
                scopedSessions = unified.sessions ?? []
            }
        } catch {
            lastError = Self.describe(error)
        }
    }

    /// Load one page more of the conversation list.
    ///
    /// The desktop keeps a window on the list and grows it when the reader
    /// reaches the end, so the older conversations are there when they are
    /// looked for (apps/desktop/src/store/layout.ts, `bumpSessionsLimit`).
    /// Without it the history would stop at the first page and the older
    /// groups would never fill.
    ///
    /// The window only grows while a page comes back full: a short page means
    /// the list has reached its end, and asking for more would only grow the
    /// limit for nothing.
    func loadMoreSessions() async {
        guard !isLoadingSessions else { return }
        guard sessions.count >= sessionsLimit else { return }
        sessionsLimit += Self.sessionsPageSize
        await loadSessions()
    }

    /// Grow the window when the reader reached the end of the list.
    ///
    /// Only the last conversation in the list can trigger it, so scrolling
    /// through the middle of the list asks for nothing.
    func loadMoreSessionsIfNeeded(after id: String, scope: SessionScope = .active) async {
        if scope.isUnified {
            guard scopedSessions.last?.id == id else { return }
            await loadMoreScopedSessions()
            return
        }
        guard sessions.last?.id == id else { return }
        await loadMoreSessions()
    }

    /// The same for the wider list.
    private func loadMoreScopedSessions() async {
        guard !isLoadingSessions else { return }
        guard scopedSessions.count >= scopedSessionsLimit else { return }
        scopedSessionsLimit += Self.sessionsPageSize
        await loadSessions()
    }

    func openSession(_ session: SessionInfo) async {
        // A turn that is still streaming would lose the rest of its events
        // when the transcript is replaced, so switching stops listening first.
        if isStreaming { cancelStreaming() }
        currentSessionID = session.id
        runtimeSessionID = nil
        do {
            // The latest page: a long conversation opened on its oldest
            // messages reads as the wrong conversation.
            let response = try await client.sessionMessages(id: session.id, limit: 200, order: "latest")
            turns = HermesTurn.transcript(from: response.messages ?? [])
        } catch {
            lastError = Self.describe(error)
            turns = []
        }
    }

    /// Start a fresh conversation. The gateway mints the session on the first
    /// message; nothing is created here.
    func startNewSession() {
        guard !isStreaming else { return }
        currentSessionID = nil
        runtimeSessionID = nil
        turns = []
        activeToolCalls = []
        pendingReasoning = ""
    }

    // MARK: - Attachments

    func addPendingImage(_ image: PendingImage) {
        pendingImages.append(image)
    }

    func removePendingImage(_ id: UUID) {
        pendingImages.removeAll { $0.id == id }
    }

    func addPendingFile(_ path: String) {
        guard !pendingFiles.contains(path) else { return }
        pendingFiles.append(path)
    }

    func removePendingFile(_ path: String) {
        pendingFiles.removeAll { $0 == path }
    }

    func deleteSession(_ session: SessionInfo) async {
        do {
            try await client.deleteSession(id: session.id)
            sessions.removeAll { $0.id == session.id }
            scopedSessions.removeAll { $0.id == session.id }
            if currentSessionID == session.id {
                currentSessionID = nil
                runtimeSessionID = nil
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
            if let index = scopedSessions.firstIndex(where: { $0.id == session.id }) {
                scopedSessions[index].pinned = pinned
            }
        } catch {
            lastError = Self.describe(error)
        }
    }

    func setArchived(_ session: SessionInfo, archived: Bool) async {
        do {
            try await client.mutateSession(id: session.id, body: ["archived": .bool(archived)])
            sessions.removeAll { $0.id == session.id }
            scopedSessions.removeAll { $0.id == session.id }
        } catch {
            lastError = Self.describe(error)
        }
    }

    /// The "/" palette's entries, from the gateway.
    ///
    /// The desktop asks `complete.slash` for the list, so the phone shows the
    /// commands this deployment actually has — the goal commands, the skills,
    /// the options — instead of a hardcoded table that goes stale.
    func slashCompletions(for text: String) async -> [SlashCommandEntry] {
        guard text.hasPrefix("/") else { return [] }
        var params: [String: HermesValue] = ["text": .string(text)]
        // The live session, when there is one: that is what binds the list to
        // the session's own profile and project skills.
        if let sessionID = runtimeSessionID ?? currentSessionID { params["session_id"] = .string(sessionID) }
        guard let result = try? await socket.call("complete.slash", params: params),
              case .object(let fields) = result,
              let items = fields["items"]?.array
        else { return [] }

        return items.compactMap { item -> SlashCommandEntry? in
            guard case .object(let entry) = item else { return nil }
            let name = entry["text"]?.string ?? entry["display"]?.string ?? ""
            guard !name.isEmpty else { return nil }
            let display = entry["display"]?.string ?? name
            let meta = entry["meta"]?.string ?? ""
            let kind: SlashCommandEntry.Kind = entry["kind"]?.string == "skill" ? .skill : .command
            return SlashCommandEntry(
                id: "gw:\(name)",
                name: display,
                description: meta,
                kind: kind,
                token: name
            )
        }
    }

    func search(_ query: String) async -> [SessionSearchResult] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return (try? await client.searchSessions(query: query)) ?? []
    }

    // MARK: - Messaging

    /// Send a turn. A new chat is created on the gateway first; the turn is
    /// then admitted under the live session's id and streams as events.
    func send(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let images = pendingImages
        let files = pendingFiles
        // A command the phone runs itself is an operation, not a prompt — and
        // /stop must interrupt a running turn, so it is checked before the busy
        // guard. Only bare text qualifies: an operation and an attachment never
        // mix.
        if !trimmed.isEmpty, images.isEmpty, files.isEmpty,
           let command = SlashCommand.parse(trimmed) {
            draft = ""
            await runSlash(command)
            return
        }
        guard (!trimmed.isEmpty || !images.isEmpty || !files.isEmpty), !isStreaming else { return }

        // An attachment with no words still has to say something: that row is
        // what titles the conversation.
        let prompt: String
        if !trimmed.isEmpty {
            prompt = trimmed
        } else if !images.isEmpty {
            prompt = "這張圖片裡有什麼？"
        } else {
            prompt = "這個檔案裡有什麼？"
        }

        var userTurn = HermesTurn(id: UUID().uuidString, role: .user)
        userTurn.text = prompt
        turns.append(userTurn)

        let assistant = HermesTurn(id: UUID().uuidString, role: .assistant)
        turns.append(assistant)
        draft = ""

        isStreaming = true
        activeToolCalls = []
        pendingReasoning = ""

        streamTask = Task { [weak self] in
            guard let self else { return }
            await self.runTurn(text: prompt, images: images, files: files, turnID: assistant.id)
            await self.loadSessions()
        }
    }

    private func runTurn(text: String, images: [PendingImage], files: [String], turnID: String) async {
        let events = await socket.events()
        // Events are applied as they arrive, so a slow admission receipt can
        // never hold the reply back.
        let consumer = Task { [weak self] in
            guard let self else { return }
            for await event in events {
                apply(event, turnID: turnID)
                // Only the completion ends a turn: an `error` event is a
                // session-level failure the gateway reports before it.
                if case .completed = event { break }
            }
        }

        var runtime = ""
        // The images that went up, so a failure can take them back.
        var staged: [String] = []
        do {
            runtime = try await attach(storedSessionID: currentSessionID)
            runtimeSessionID = runtime
            // The attachments go up right before the turn: the gateway queues
            // them on the live session, which is reaped when the socket drops.
            for image in images {
                let result = try await socket.call(
                    "image.attach_bytes",
                    params: [
                        "session_id": .string(runtime),
                        "content_base64": .string(image.jpegData.base64EncodedString()),
                        "filename": .string(image.filename),
                    ]
                )
                if let path = result.object?["path"]?.string { staged.append(path) }
            }
            var prompt = text
            for path in files {
                let result = try await socket.call(
                    "file.attach",
                    params: ["session_id": .string(runtime), "path": .string(path)]
                )
                if let reference = result.object?["ref_text"]?.string, !reference.isEmpty {
                    prompt += prompt.isEmpty ? reference : " " + reference
                }
            }
            _ = try await socket.call(
                "prompt.submit",
                params: ["session_id": .string(runtime), "text": .string(prompt)]
            )
        } catch {
            // An image that went up before the failure is queued on the session
            // for the next turn; take it back so it does not ride a message the
            // user did not mean it for.
            for path in staged {
                _ = try? await socket.call(
                    "image.detach",
                    params: ["session_id": .string(runtime), "path": .string(path)]
                )
            }
            // A refused turn streams nothing; without this the bubble spins
            // forever and the reason never reaches the reader.
            if !Task.isCancelled { lastError = Self.describe(error) }
            consumer.cancel()
            await consumer.value
            finishTurn(turnID: turnID)
            return
        }

        pendingImages.removeAll { images.contains($0) }
        pendingFiles.removeAll { files.contains($0) }

        await withTaskCancellationHandler {
            await consumer.value
        } onCancel: {
            consumer.cancel()
        }
        finishTurn(turnID: turnID)
        await fillTurnFromTranscript(turnID: turnID)
    }

    /// The id the gateway addresses this session by, creating the session when
    /// the chat is new. The gateway mints both ids; a client-invented key is
    /// refused with 4007.
    private func attach(storedSessionID: String?) async throws -> String {
        if let storedSessionID {
            let snapshot = try await socket.call(
                "session.resume",
                params: [
                    "session_id": .string(storedSessionID),
                    "defer_history": .bool(true),
                    "omit_messages": .bool(true),
                ]
            )
            guard let runtime = snapshot.object?["session_id"]?.string, !runtime.isEmpty else {
                throw HermesError.decoding("session.resume 沒有回傳 session_id")
            }
            if let generation = snapshot.object?["execution_generation"]?.number {
                executionGenerations[runtime] = Int(generation)
            }
            return runtime
        }

        let created = try await socket.call("session.create", params: ["source": .string("desktop")])
        guard let fields = created.object,
              let runtime = fields["session_id"]?.string, !runtime.isEmpty,
              let stored = fields["stored_session_id"]?.string, !stored.isEmpty
        else {
            throw HermesError.decoding("session.create 沒有回傳 session_id 與 stored_session_id")
        }
        currentSessionID = stored
        return runtime
    }

    /// Fill an empty assistant bubble from the gateway's own transcript.
    ///
    /// The turn is addressed by its local id, so the row the reader sees is
    /// the one that changes; the transcript is the authority for what the
    /// agent actually said.
    private func fillTurnFromTranscript(turnID: String) async {
        guard let sessionID = currentSessionID,
              let index = turns.firstIndex(where: { $0.id == turnID }),
              // Only the text decides: a turn that ran tools but streamed no
              // words is exactly the case this covers.
              turns[index].text.isEmpty
        else { return }
        guard let response = try? await client.sessionMessages(id: sessionID, limit: 40, order: "latest"),
              let messages = response.messages, !messages.isEmpty
        else { return }

        // The last assistant message is the answer to the turn that just ran.
        guard let answer = messages.last(where: { $0.resolvedRole == .assistant }) else { return }
        let text = answer.resolvedText
        guard !text.isEmpty else { return }
        turns[index].text = text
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
        guard let runtimeSessionID else { return }
        _ = try? await socket.call("session.interrupt", params: ["session_id": .string(runtimeSessionID)])
        cancelStreaming()
    }

    /// Answer an approval the gateway raised. `choice` is one of `once`,
    /// `session`, `always`, `deny`.
    func answerApproval(promptID: String, choice: String, reason: String? = nil) async {
        guard let request = pendingPrompts.first(where: { $0.id == promptID }) else { return }
        pendingPrompts.removeAll { $0.id == promptID }

        if request.answersViaRPC {
            // The contract names the prompt `request_id`; anything else is
            // refused as an unknown param before the decision is delivered.
            var params: [String: HermesValue] = [
                "session_id": request.params["session_id"] ?? .string(""),
                "request_id": .string(promptID),
                "choice": .string(choice),
            ]
            if let reason, !reason.isEmpty { params["reason"] = .string(reason) }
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

        case .toolCallEnd(let id, let name, let state, let output, let durationSeconds, let isError, let headline):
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
                duration: durationSeconds,
                headline: headline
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

        case .completed(_, let finalText):
            if let finalText, !finalText.isEmpty, turns[index].text.isEmpty {
                turns[index].text = finalText
            }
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
        restartSubagents()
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

// MARK: - Slash commands the phone runs itself

extension HermesStore {
    /// Run a command the phone handles without asking the agent.
    ///
    /// Each maps onto the operation the gateway's own slash table names
    /// (hermes_cli/gateway_chat_commands.py, VIEW_ROUTES): /stop is an
    /// interrupt, /title a rename, /undo and /retry a rewind, /compress a
    /// compression, /branch a branch, /model a switch. Typed into the composer
    /// they are operations, not text.
    func runSlash(_ command: SlashCommand) async {
        switch command {
        case .stop:
            await interruptTurn()
            slashNote("已送出停止。")

        case .newSession:
            startNewSession()
            slashNote("已開新對話。")

        case .title(let name):
            guard let sessionID = liveSessionID else {
                slashNote("這個對話還沒有存到閘道器上，先送一則訊息再命名。")
                return
            }
            guard let name, !name.isEmpty else {
                slashNote("用法：/title 對話名稱")
                return
            }
            await slashMutate(operation: "rename", payload: ["title": .string(name)], sessionID: sessionID, reloadTranscript: false)
            await loadSessions()

        case .undo(let turnsBack):
            guard let sessionID = liveSessionID else {
                slashNote("這個對話還沒有開始，沒有可撤銷的回合。")
                return
            }
            guard let target = await userTurnMessage(turnsBack: turnsBack),
                  let rowID = durableRowID(target) else {
                slashNote("找不到第 \(turnsBack) 個使用者回合。")
                return
            }
            await slashMutate(operation: "rewind", payload: ["target_message_id": .number(Double(rowID))], sessionID: sessionID, reloadTranscript: true)

        case .retry:
            guard !isStreaming else {
                slashNote("正在回應中，等這一輪結束再重試。")
                return
            }
            guard let sessionID = liveSessionID else {
                slashNote("這個對話還沒有開始，沒有可重試的回合。")
                return
            }
            guard let target = await userTurnMessage(turnsBack: 1),
                  let rowID = durableRowID(target) else {
                slashNote("沒有可重送的使用者回合。")
                return
            }
            let resend = target.resolvedText
            guard !resend.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                slashNote("上一回合沒有可重送的文字。")
                return
            }
            let rewound = await slashMutate(operation: "rewind", payload: ["target_message_id": .number(Double(rowID))], sessionID: sessionID, reloadTranscript: true)
            // Only a rewind that landed is retried: a refused one has already
            // been reported, and resending after it would duplicate the turn.
            guard rewound else { return }
            draft = ""
            await send(resend)

        case .compress(let preview, let keepLast):
            guard let sessionID = liveSessionID else {
                slashNote("這個對話還沒有開始，沒有可壓縮的脈絡。")
                return
            }
            var payload: [String: HermesValue] = [:]
            if preview { payload["preview"] = .bool(true) }
            if let keepLast {
                payload["partial"] = .bool(true)
                payload["keep_last"] = .number(Double(keepLast))
            }
            await slashMutate(operation: "compress", payload: payload, sessionID: sessionID, reloadTranscript: true)

        case .branch:
            guard let sessionID = liveSessionID else {
                slashNote("這個對話還沒有開始，沒有可分支的內容。")
                return
            }
            // The gateway's branch copies the transcript as it stands; it
            // carries no title (the desktop sends an empty payload), so the
            // branched session is named by the gateway, not here.
            await slashMutate(operation: "branch", payload: [:], sessionID: sessionID, reloadTranscript: false)
            await loadSessions()

        case .model(let name):
            guard !name.isEmpty else {
                slashNote("用法：/model 模型名稱，或到設定與模型切換。")
                return
            }
            guard let sessionID = liveSessionID else {
                slashNote("這個對話還沒有開始，先到設定與模型切換。")
                return
            }
            await slashMutate(operation: "model", payload: ["model": .string(name)], sessionID: sessionID, reloadTranscript: false)

        case .help:
            slashNote(Self.slashHelp)
        }
    }

    /// What the phone runs itself.
    static let slashHelp = """
    手機自己執行的指令：/stop 停止、/new 開新對話、/title 名稱、/undo [N] 撤銷、
    /retry 重試上一回合、/compress [--preview] [here N] 壓縮脈絡、/branch 分支、
    /model 模型名稱、/help。其餘指令由閘道器或模型處理，直接送出即可。
    """

    /// The live session id, or the stored one when nothing has run yet.
    private var liveSessionID: String? { runtimeSessionID ?? currentSessionID }

    /// Does this text name a command the phone runs itself?
    func handlesSlash(_ text: String) -> Bool {
        SlashCommand.parse(text) != nil
    }

    /// Show a line in the transcript without asking the agent.
    private func slashNote(_ text: String) {
        var turn = HermesTurn(id: UUID().uuidString, role: .system)
        turn.text = text
        turns.append(turn)
    }

    /// One fenced own-surface write, with the identity the gateway requires.
    @discardableResult
    private func slashMutate(
        operation: String,
        payload: [String: HermesValue],
        sessionID: String,
        reloadTranscript: Bool
    ) async -> Bool {
        var landed = false
        do {
            // The revision and the generation a write is fenced by come off one
            // session.resume — the same read the gateway's own mutation path
            // makes (gateway_mutations.py). The REST snapshot can carry a null
            // generation, and a rewind or a compression presented without one is
            // refused, so the resume is the source of record here.
            guard let resume = await slashResume(sessionID: sessionID) else {
                slashNote("讀不到這個對話的目前狀態，沒有可寫入的版本。")
                return false
            }
            _ = try await socket.sessionMutate(
                sessionID: resume.runtime,
                identity: SessionMutationIdentity(
                    requestID: UUID().uuidString.lowercased(),
                    expectedRevision: resume.revision,
                    expectedGeneration: resume.generation
                ),
                operation: operation,
                payload: payload
            )
            lastError = nil
            slashNote(operationDoneNote(operation))
            landed = true
        } catch {
            let described = Self.describe(error)
            lastError = described
            slashNote(operation + " 沒有完成：" + described)
        }
        if reloadTranscript {
            await refreshTranscript()
        }
        return landed
    }

    /// The revision and execution generation a slash mutation is fenced by.
    ///
    /// Both come off one session.resume, the read the gateway's own mutation
    /// path makes, so the pair can never disagree. Nil when the session cannot
    /// be resumed.
    private func slashResume(sessionID: String) async -> (revision: Int, generation: Int?, runtime: String)? {
        // session.resume addresses the durable session key, not the runtime id a
        // live turn mints — the two are never the same, and a stored-key resume
        // is what opens a session in the first place (attach does the same). The
        // reply's session_id is the runtime id a session-scoped write must use,
        // so a conversation opened but never run still gets one.
        let key = currentSessionID ?? sessionID
        guard let result = try? await socket.call(
            "session.resume",
            params: ["session_id": .string(key)]
        ), case .object(let fields) = result,
              let runtime = fields["session_id"]?.string, !runtime.isEmpty else { return nil }
        let revision = (fields["revision"]?.number).flatMap { Int($0) } ?? 0
        let generation = (fields["execution_generation"]?.number).flatMap { Int($0) }
        return (revision, generation, runtime)
    }

    private func operationDoneNote(_ operation: String) -> String {
        switch operation {
        case "rename": return "已更新對話名稱。"
        case "rewind": return "已回退對話。"
        case "compress": return "已壓縮對話脈絡。"
        case "branch": return "已分支出新的對話。"
        case "model": return "已切換模型。"
        default: return "已完成 " + operation + "。"
        }
    }

    /// The durable id a rewind names: the message's own row id, an integer the
    /// gateway archives from. The transcript's wire row sends it as "id";
    /// "rowID" is the fallback for a payload that names it that way.
    private func durableRowID(_ message: SessionMessage) -> Int? {
        if let raw = message.id, let value = Int(raw) { return value }
        if let raw = message.rowID, let value = Int(raw) { return value }
        return nil
    }

    /// The Nth-newest user turn a rewind can target, or nil when there are fewer.
    ///
    /// The transcript endpoint answers oldest-first, so the Nth-newest sits at
    /// "count - N". A turn counts only when it is a live, human-authored row:
    /// not compacted, not archived, and not a display-only kind other than a
    /// typed steer — the gateway's own user-turn filter
    /// (gateway_chat_commands.py _user_turns).
    private func userTurnMessage(turnsBack: Int) async -> SessionMessage? {
        // The transcript endpoint is addressed by the stored session key, not
        // the runtime id a live turn mints; a runtime id 404s here.
        guard let sessionID = currentSessionID else { return nil }
        guard let response = try? await client.sessionMessages(
            id: sessionID,
            limit: 200,
            order: "latest"
        ) else { return nil }
        let userRows = (response.messages ?? []).filter { message in
            (message.role ?? "").lowercased() == "user"
                && durableRowID(message) != nil
                && message.compacted != true
                && message.active != false
                && ["", "steer"].contains(message.displayKind ?? "")
        }
        guard userRows.count >= turnsBack else { return nil }
        return userRows[userRows.count - turnsBack]
    }

    /// Re-read the transcript after a write that changed it. The transcript
    /// endpoint is addressed by the stored session key, not the runtime id.
    private func refreshTranscript() async {
        guard let sessionID = currentSessionID else { return }
        guard let response = try? await client.sessionMessages(
            id: sessionID,
            limit: 200,
            order: "latest"
        ) else { return }
        turns = HermesTurn.transcript(from: response.messages ?? [])
    }
}
