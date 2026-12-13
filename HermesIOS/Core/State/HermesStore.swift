import Foundation
import Observation
import SwiftUI

/// A model pick waiting for the session that will carry it — the desktop's
/// composer pick: `session.create` takes it as the new session's override.
struct ModelPick: Equatable {
    var provider: String?
    var model: String
}

/// The gateway's expensive-model guard answer, held until the user decides:
/// `config.set` came back `confirm_required` and the switch did not land.
struct ModelSwitchConfirm: Equatable {
    var provider: String?
    var model: String
    var message: String
}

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
    /// The gateway projects (`projects.list`), the targets of the
    /// move-to-project action.
    private(set) var projects: [HermesProject] = []
    /// The deployment has no projects RPC (an older gateway): the move
    /// action stays out of the menu instead of failing.
    private(set) var projectsUnavailable = false
    private(set) var turns: [HermesTurn] = []
    /// The transcript page state behind the "show earlier" control: the
    /// gateway pages the transcript backward with a cursor
    /// (web_routers/sessions.py get_session_messages).
    private(set) var hasOlderMessages = false
    private(set) var isLoadingOlderMessages = false
    @ObservationIgnored private var transcriptNextCursor: String?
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

    /// The approval-bypass state the gateway reports per conversation
    /// (`session.info`'s `yolo`, server.py::_session_info). It ORs the global
    /// approvals.mode, the process environment and the session's own flag, so
    /// it is the bypass the reader actually gets, not the per-session flag.
    private(set) var sessionYolo: [String: Bool] = [:]
    /// The global approval mode reported beside it (`approval_mode`; "off" is
    /// the global bypass, which makes the per-session switch moot).
    private(set) var sessionApprovalMode: [String: String] = [:]

    /// One conversation's live model pair, as `session.info` reports it —
    /// what the conversation is actually running. The profile default in
    /// `selectedModelID` is what a *new* conversation would get; the desktop
    /// marks its picker against this pair, not the default.
    struct SessionLiveModel: Hashable {
        var model: String
        var provider: String
    }

    private(set) var sessionLiveModels: [String: SessionLiveModel] = [:]

    /// One conversation's live reasoning state: the effort in force ("" =
    /// inherit the model's default) and the level the route actually sends
    /// for it (`reasoning_effort_wire`; "" = unknown or verbatim).
    struct SessionLiveReasoning: Hashable {
        var effort: String
        var wire: String
    }

    private(set) var sessionLiveReasoning: [String: SessionLiveReasoning] = [:]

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
    /// When the running turn's reasoning began and ended. Live measurement
    /// only — a stored block carries none, so it reads as 已思考.
    private(set) var reasoningBegunAt: Date?
    private(set) var reasoningEndedAt: Date?
    /// Tool rows the reader hid this app session (desktop's tool-dismiss.ts:
    /// in-memory, and a transcript reload brings them back).
    private(set) var dismissedToolRows: Set<String> = []
    /// The tool the model is still emitting a call for.
    private(set) var pendingToolName: String?
    /// The generation fence the gateway demands on every control verb.
    private(set) var executionGenerations: [String: Int] = [:]
    /// The approvals and clarifies the gateway is blocked on.
    private(set) var pendingPrompts: [HermesGatewaySocket.ServerRequest] = []
    var selectedModelID: String?
    /// The provider beside `selectedModelID`, so a model pick can go back
    /// out as `"<model> --provider <provider>"` the way the desktop does.
    var selectedModelProvider: String?
    /// A model picked before any session exists. The desktop persists a
    /// composer pick and `session.create` carries it as the new session's
    /// override; the phone does the same until the first turn creates one.
    var modelPickStash: ModelPick?
    /// The folder ONE new conversation starts in.
    ///
    /// The desktop picks the folder in the composer before the first message
    /// and ships it with the create
    /// (apps/desktop/src/app/session/hooks/use-session-actions/session-create-request.ts:183-186):
    /// a deliberate pick rides as `cwd` plus `cwd_explicit`, so it outranks
    /// the profile's own `terminal.cwd` for that conversation alone
    /// (gateway/session_policy.py:458-460, :494-495). The phone's pick is the
    /// same shape, and it is this conversation's own: the remembered default
    /// (Core/Storage/SessionWorkspace) stays the fallback for every other new
    /// chat and is never rewritten by it.
    private(set) var pendingWorkingDirectory: String?
    /// Bumped when a bare `/model` should open the model picker — the state
    /// layer has no sheets, so the chat surface watches this and presents it.
    var modelPickerOpenRequest = 0
    /// An expensive-model pick came back `confirm_required`: the switch did
    /// not land. The chat surface asks, then re-sends the same switch
    /// confirmed.
    var modelSwitchConfirm: ModelSwitchConfirm?
    var draft = ""
    /// Images the user attached to the next message. They stay on the phone
    /// until the turn is sent.
    var pendingImages: [PendingImage] = []
    /// Workspace files the user attached to the next message.
    var pendingFiles: [String] = []
    /// The prompts this phone handed the gateway's queue, oldest first.
    ///
    /// The gateway owns the FIFO (a queued admission on `prompt.submit`,
    /// submit.ts); the phone keeps the list so the count and the next prompt
    /// can be read back.
    private(set) var queuedPrompts: [String] = []
    /// The conversation whose resume ran out of retries, if one did.
    ///
    /// The desktop latches the same state in the core
    /// ($resumeExhaustedSessionId) and puts the stranded-session wall over
    /// the thread; the chat surface watches this to do the same.
    private(set) var resumeExhaustedSessionID: String?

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
    /// The server the cold-start restore already ran for.
    @ObservationIgnored private var restoredForServer: String?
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
        // The notification coordinator reads the same preferences and answers
        // the approval buttons its notifications carry.
        NotificationCoordinator.shared.attach(settings: settings)
        NotificationCoordinator.shared.approvalHandler = { [weak self] promptID, sessionID, approve in
            Task {
                await self?.answerApprovalFromNotification(
                    promptID: promptID,
                    sessionID: sessionID,
                    approve: approve
                )
            }
        }
        // Another server has its own profiles, so the one this phone had
        // selected belongs to the server that is no longer connected.
        if activeBaseURL != settings.normalizedServerURL {
            activeProfileName = nil
            await HermesProfile.shared.set(nil)
        }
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
            // A reconnect replays the state that already existed, so the
            // desktop holds OS notifications back for four seconds after the
            // socket opens (store/notify-baseline.ts).
            NotificationCoordinator.shared.markBaseline()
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
                notifyPrompt(request)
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
        async let pr: Void = loadProjects()
        _ = await (s, c, m, p, r, g, cfg, pr)
        // A cold start reopens the conversation that was on screen last time.
        await restoreLastSessionIfEnabled()
    }

    // MARK: - Active profile

    /// The profile the phone is pointed at.
    ///
    /// The desktop swaps the live gateway onto the target profile's backend
    /// (apps/desktop/src/store/profile.ts, `selectProfile`); the phone talks
    /// to one gateway, so the profile rides on every request as `?profile=`
    /// (HermesClient.perform). The gateway's `POST /api/profiles/active` is
    /// not the way here: it only moves the sticky active profile and never
    /// retargets a running dashboard.
    private(set) var activeProfileName: String?

    /// Point the phone at another profile and reload what that change touches.
    func setActiveProfile(_ name: String?) async {
        await client.setProfile(name)
        activeProfileName = name
        // The open conversation belongs to the profile it was opened in, and
        // the gateway only knows a session id inside its own profile.
        if isStreaming { cancelStreaming() }
        startNewSession()
        await loadSessions()
        await loadCapabilities()
        await loadModelInfo()
        await loadConfig()
        await loadRoutines()
        await loadMessaging()
    }

    // MARK: - Last conversation

    /// The conversation that was open when the app was last used.
    ///
    /// The desktop keeps it per profile in its own store
    /// (apps/desktop/src/store/session.ts, `setRememberedSessionId`); the
    /// phone has no such store, so the id lives in user defaults — scoped by
    /// the server, because two servers are two machines with different
    /// conversations.
    var rememberedSessionID: String? {
        let id = UserDefaults.standard
            .string(forKey: Self.rememberedSessionKey(for: activeBaseURL?.absoluteString))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let id, !id.isEmpty else { return nil }
        return id
    }

    /// Remember the conversation that is open now.
    func rememberCurrentSession() {
        let defaults = UserDefaults.standard
        let key = Self.rememberedSessionKey(for: activeBaseURL?.absoluteString)
        guard let id = currentSessionID, !id.isEmpty else {
            defaults.removeObject(forKey: key)
            return
        }
        defaults.set(id, forKey: key)
    }

    /// Drop the remembered conversation: the gateway no longer has it, so a
    /// cold start must not try to reopen it again.
    private func forgetRememberedSession() {
        UserDefaults.standard.removeObject(
            forKey: Self.rememberedSessionKey(for: activeBaseURL?.absoluteString)
        )
    }

    /// Where the remembered conversation lives. Scoped by the server the way
    /// SessionWorkspace scopes the working directory.
    private static func rememberedSessionKey(for server: String?) -> String {
        let name = (server ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "hermes.session.lastSession" : "hermes.session.lastSession.(\(name))"
    }

    /// Reopen the conversation that was on screen when the app was last used.
    ///
    /// The desktop resolves the remembered id on a cold start and drops it
    /// when the gateway no longer has the conversation
    /// (apps/desktop/src/app/contrib/hooks/use-desktop-integrations.ts,
    /// `restoreRememberedSession`); the phone does the same — a conversation
    /// that is gone is forgotten quietly instead of raising the wall.
    func restoreLastSessionIfEnabled() async {
        let server = activeBaseURL?.absoluteString
        // Once per server: a later reload must not drag the reader back to the
        // conversation they left.
        guard restoredForServer != server else { return }
        restoredForServer = server
        guard currentSessionID == nil else { return }
        guard let remembered = rememberedSessionID else { return }
        guard await isResumeLastSessionEnabled() else { return }
        // The conversation may be gone on the gateway (deleted elsewhere).
        guard let session = try? await client.session(id: remembered) else {
            forgetRememberedSession()
            return
        }
        await openSession(session)
    }

    /// Whether the gateway reopens the last conversation on a cold start
    /// (`display.resume_last_session`).
    ///
    /// The key is not part of the shared `HermesConfig` model, so the raw
    /// config record is read; a record without the key means on — the
    /// gateway's own default.
    private func isResumeLastSessionEnabled() async -> Bool {
        guard let record = try? await client.configRecord() else { return false }
        guard let display = record["display"]?.object else { return true }
        return display["resume_last_session"]?.bool ?? true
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
            sessions = applyUnreadGuard(page.sessions ?? [])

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
                scopedSessions = applyUnreadGuard(unified.sessions ?? [])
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
        // The sessions list already carries the conversation's model pair
        // (SessionInfo.model/provider); seed the live state so the toolbar
        // reads the session's model the moment it opens, and the session.info
        // that follows corrects anything stale.
        if let model = session.model, !model.isEmpty {
            sessionLiveModels[session.id] = SessionLiveModel(
                model: model, provider: session.provider ?? "")
        }
        // Opening any conversation leaves a previous wall behind; a failure
        // below re-arms it for this one. Hidden tool rows go with it.
        resumeExhaustedSessionID = nil
        dismissedToolRows = []
        // Opening a conversation clears its unread flag — the user is now
        // looking at it (the desktop's clearUnreadOnOpen). Best-effort and
        // off the critical path: a failed write is healed by the next honest
        // refresh. The desktop clears the whole conversation family; the
        // phone clears the row it opened.
        if session.unread == true {
            Task { await setUnread(session, unread: false) }
        }
        // The desktop retries a cold resume before it declares the route
        // stranded (retryHydrationTimeoutOnce plus the armed resume's
        // attempts); the phone makes the same tries, then raises the same
        // wall instead of showing an empty transcript.
        var lastFailure: Error?
        for attempt in 1...Self.resumeAttempts {
            // A newer open took over while this one slept.
            guard currentSessionID == session.id else { return }
            do {
                // The latest page: a long conversation opened on its oldest
                // messages reads as the wrong conversation.
                let response = try await client.sessionMessages(id: session.id, limit: 200, order: "latest")
                turns = HermesTurn.transcript(from: response.messages ?? [])
                hasOlderMessages = response.pagination?.hasMore == true
                transcriptNextCursor = response.pagination?.nextCursor
                resumeExhaustedSessionID = nil
                rememberCurrentSession()
                return
            } catch {
                lastFailure = error
                if attempt < Self.resumeAttempts {
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        }
        guard currentSessionID == session.id else { return }
        if let lastFailure { lastError = Self.describe(lastFailure) }
        turns = []
        hasOlderMessages = false
        transcriptNextCursor = nil
        resumeExhaustedSessionID = session.id
        // The conversation is stranded, so a cold start must not try to
        // reopen it.
        forgetRememberedSession()
    }

    /// How many times a cold resume is tried before the wall goes up.
    private static let resumeAttempts = 3

    /// The stranded wall's retry (the desktop's
    /// resume-exhausted-overlay onRetryResume): the latch clears and the same
    /// stored key is resumed again.
    func retryResume() async {
        guard let id = resumeExhaustedSessionID ?? currentSessionID else { return }
        resumeExhaustedSessionID = nil
        await openSession(SessionInfo(id: id))
    }

    /// Start a fresh conversation. The gateway mints the session on the first
    /// message; nothing is created here.
    func startNewSession() {
        guard !isStreaming else { return }
        currentSessionID = nil
        runtimeSessionID = nil
        // A conversation started without a folder pick starts where the
        // remembered default points, the way the desktop's bare new chat
        // starts detached from any workspace the user did not name
        // (apps/desktop/src/store/session.ts:1956-1969).
        pendingWorkingDirectory = nil
        // A fresh draft leaves the stranded-session wall behind.
        resumeExhaustedSessionID = nil
        dismissedToolRows = []
        turns = []
        activeToolCalls = []
        pendingReasoning = ""
        reasoningBegunAt = nil
        reasoningEndedAt = nil
        hasOlderMessages = false
        isLoadingOlderMessages = false
        transcriptNextCursor = nil
        // A fresh draft is what the phone comes back to, so the conversation
        // that was open before is not the one to reopen.
        forgetRememberedSession()
    }

    /// Start a fresh conversation in a given working directory.
    ///
    /// The desktop opens the conversation right after it made a worktree
    /// (worktree-dialog.tsx, requestStartWorkSession); the phone has no host
    /// call to make, so the directory is remembered and the next
    /// `session.create` carries it as an explicit cwd (Core/Storage/
    /// SessionWorkspace).
    func startNewSession(inWorkingDirectory cwd: String) {
        guard !isStreaming else { return }
        SessionWorkspace.remember(cwd, server: activeBaseURL?.absoluteString)
        startNewSession()
    }

    /// Start a fresh conversation with the model and the folder picked for it.
    ///
    /// The desktop's fresh chat names both before the first message — the
    /// folder in the composer's workspace pill
    /// (apps/desktop/src/app/chat/composer/controls.tsx:339-346) and the model
    /// in the composer's model pill — and ships them with the create
    /// (apps/desktop/src/app/session/hooks/use-session-actions/session-create-request.ts:180-197).
    ///
    /// Both picks belong to this conversation alone. The model rides the
    /// create as the session's own override, exactly like the composer's
    /// manual pick (session-create-request.ts:137-139, :155-164), so the
    /// profile's own model default is left alone; the folder rides it as an
    /// explicit cwd, so the profile's configured `terminal.cwd` is left alone
    /// too (gateway/session_policy.py:458-460, :494-495).
    func startNewSession(model: ModelPick?, workingDirectory: String?) {
        guard !isStreaming else { return }
        startNewSession()
        if let model, !model.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            // The chat page's model picker paints the pick the same way
            // (HermesStore.switchModel): the toolbar shows it, and with no
            // live session to switch it waits for the create to carry it.
            selectedModelID = model.model
            selectedModelProvider = model.provider
            modelPickStash = model
        }
        let cwd = (workingDirectory ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        pendingWorkingDirectory = cwd.isEmpty ? nil : cwd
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

    /// Hide a tool row for the rest of this app session (the desktop's
    /// dismissToolRow); a transcript reload brings it back.
    func dismissToolRow(_ id: String) {
        dismissedToolRows.insert(id)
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

    /// Toggle a conversation's persisted read-state watermark
    /// (PATCH /api/sessions/{id} `unread`; the desktop's
    /// session-unread-remote.ts markSessionUnread). The gateway derives the
    /// flag from its read watermark, so it survives restarts and every
    /// surface sees the same dot.
    func setUnread(_ session: SessionInfo, unread: Bool) async {
        // Guard the write first: a list page already in flight can land after
        // the PATCH carrying the OLD value (the desktop's write guard,
        // session-unread-remote.ts UNREAD_WRITE_GUARD_MS).
        unreadWriteGuard[session.id] = (Date(), unread)
        do {
            try await client.mutateSession(id: session.id, body: ["unread": .bool(unread)])
            if let index = sessions.firstIndex(where: { $0.id == session.id }) {
                sessions[index].unread = unread
            }
            if let index = scopedSessions.firstIndex(where: { $0.id == session.id }) {
                scopedSessions[index].unread = unread
            }
        } catch {
            // The write failed: the gateway kept the old value, so the guard
            // must not keep asserting the new one.
            unreadWriteGuard[session.id] = nil
            lastError = Self.describe(error)
        }
    }

    /// Read the gateway projects (`projects.list`).
    ///
    /// The desktop asks for the whole project tree; the phone needs the
    /// projects with their folders, because the conversations carry their own
    /// project (`SessionInfo.projectID`) and group themselves by it.
    func loadProjects() async {
        do {
            let result = try await socket.call("projects.list")
            let data = try HermesCoding.encoder.encode(result)
            let payload = try HermesCoding.decoder.decode(HermesProjectsPayload.self, from: data)
            projects = (payload.projects ?? []).filter { $0.archived != true }
            projectsUnavailable = false
        } catch {
            projects = []
            projectsUnavailable = true
        }
    }

    /// Move a conversation into a project.
    ///
    /// The desktop move is two writes: the workspace follows the project root
    /// folder (`session.workspace.move`, addressed by the stored key) and the
    /// membership write files the project onto the conversation
    /// (`session.mutate` operation `sidebar`, payload `project_membership`).
    /// The phone sends the membership through the same fenced REST write it
    /// uses for rename and pin.
    @discardableResult
    func moveToProject(_ session: SessionInfo, project: HermesProject) async -> Bool {
        guard let root = project.rootPath, !root.isEmpty else {
            lastError = "這個專案沒有資料夾，無法移入。"
            return false
        }
        do {
            _ = try await socket.call("session.workspace.move", params: [
                "session_key": .string(session.id),
                "cwd": .string(root),
            ])
        } catch {
            lastError = Self.describe(error)
            return false
        }
        do {
            try await client.mutateSession(id: session.id, body: [
                "project_membership": .object([
                    "state": .string("assigned"),
                    "project_id": .string(project.id),
                ])
            ])
        } catch {
            lastError = Self.describe(error)
            return false
        }
        applyMembership(sessionID: session.id, projectID: project.id, cwd: root)
        await loadSessions()
        return true
    }

    /// Leave a project (`project_membership` state `detached`; the gateway
    /// stores an empty project id for it).
    @discardableResult
    func detachFromProject(_ session: SessionInfo) async -> Bool {
        do {
            try await client.mutateSession(id: session.id, body: [
                "project_membership": .object(["state": .string("detached")])
            ])
        } catch {
            lastError = Self.describe(error)
            return false
        }
        applyMembership(sessionID: session.id, projectID: "", cwd: nil)
        await loadSessions()
        return true
    }

    /// Mirror a membership write into the loaded rows, so the list shows the
    /// new project before the next page lands.
    private func applyMembership(sessionID: String, projectID: String, cwd: String?) {
        for index in sessions.indices where sessions[index].id == sessionID {
            sessions[index].projectID = projectID
            if let cwd { sessions[index].cwd = cwd }
        }
        for index in scopedSessions.indices where scopedSessions[index].id == sessionID {
            scopedSessions[index].projectID = projectID
            if let cwd { scopedSessions[index].cwd = cwd }
        }
    }

    /// The desktop's unread write guard (session-unread-remote.ts,
    /// UNREAD_WRITE_GUARD_MS = 10 s): a list page already in flight when the
    /// flag was written can land after the ack carrying the OLD value.
    /// Guarded rows outrank that stale page for the window, so a refresh
    /// racing a mark-read never resurrects the dot.
    private var unreadWriteGuard: [String: (at: Date, value: Bool)] = [:]

    private static let unreadWriteGuardSeconds: TimeInterval = 10

    /// Re-apply the guarded values onto a freshly fetched page.
    private func applyUnreadGuard(_ rows: [SessionInfo]) -> [SessionInfo] {
        let now = Date()
        unreadWriteGuard = unreadWriteGuard.filter {
            now.timeIntervalSince($0.value.at) < Self.unreadWriteGuardSeconds
        }
        guard !unreadWriteGuard.isEmpty else { return rows }
        return rows.map { row in
            guard let entry = unreadWriteGuard[row.id] else { return row }
            var copy = row
            copy.unread = entry.value
            return copy
        }
    }

    /// Clear the read state of every listed unread conversation — the
    /// desktop's sidebar "mark all as read" (filter-menu.tsx). The desktop
    /// clears its renderer-local finished-turn dots; the phone has no such
    /// transient source, so this clears the gateway's watermark instead —
    /// the only unread state the phone sees.
    func markAllRead(_ listed: [SessionInfo]) async {
        for session in listed where session.unread == true {
            await setUnread(session, unread: false)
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
        guard !trimmed.isEmpty || !images.isEmpty || !files.isEmpty else { return }

        if isStreaming {
            // The turn is running: the desktop queues the message instead of
            // dropping it — the busy Send becomes a queue action whenever the
            // composer holds a payload
            // (apps/desktop/src/app/chat/composer/busy-submit-state.ts:44-49) —
            // and for a gateway-owned session the queue is the owner's durable
            // FIFO, the same `prompt.submit {queued: true}` the CLI's `/queue`
            // uses (apps/desktop/src/app/chat/composer/hooks/use-composer-queue.ts:452-470,
            // hermes_cli/gateway_queue.py:1-13).
            await queueBusyPrompt(text: trimmed, images: images, files: files)
            return
        }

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
        reasoningBegunAt = nil
        reasoningEndedAt = nil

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
        await rebindDurableRowIDs()
    }

    /// Learn the durable row ids the gateway gave the turn that just ran.
    ///
    /// The optimistic turns carry local ids; edits and branches address the
    /// gateway by the row numbers it minted. Without this the newest exchange
    /// offers no message action until the transcript is reloaded. The desktop
    /// rebinds the same way — from the submit receipt's survivor map, or by
    /// exact content when the client never learned an id (rewind.ts
    /// applySurvivorRowIds / resolveDurableRowId). A turn whose text matches
    /// no row keeps its nil id: the menu stays closed rather than aim a cut
    /// at a guessed row.
    private func rebindDurableRowIDs() async {
        guard let sessionID = currentSessionID else { return }
        guard let response = try? await client.sessionMessages(
            id: sessionID, limit: 200, order: "latest"
        ), let rows = response.messages else { return }

        // Rows arrive oldest-first. A row is claimed once, and only a live
        // row with a durable id is claimable — the same filter the gateway's
        // own user-turn list uses (gateway_chat_commands.py _user_turns).
        // Rows a turn already holds are claimed up front: with the same text
        // sent twice, a fresh turn must bind to the newer row, not reuse an
        // older turn's number and rewind into the wrong exchange.
        var claimed = Set(turns.compactMap { $0.rowID })
        func match(_ role: HermesRole, _ text: String) -> Int? {
            rows.first { row in
                guard let durable = durableRowID(row), !claimed.contains(durable) else { return false }
                guard row.resolvedRole == role, row.displayKind != "hidden" else { return false }
                return row.resolvedText.trimmingCharacters(in: .whitespacesAndNewlines) == text
            }.flatMap { durableRowID($0) }
        }
        for index in turns.indices {
            guard turns[index].rowID == nil else { continue }
            let role = turns[index].role
            guard role == .user || role == .assistant else { continue }
            let text = turns[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let durable = match(role, text) {
                claimed.insert(durable)
                turns[index].rowID = durable
            }
        }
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
            // The resumed session's own model — one pinned to another model
            // must not keep painting the profile default in the toolbar.
            if let info = snapshot.object?["info"]?.object,
               let model = info["model"]?.string, !model.isEmpty {
                selectedModelID = model
                selectedModelProvider = info["provider"]?.string
            }
            return runtime
        }

        // A model picked before this session existed rides along as the
        // creation override — the desktop's composer pick, and the gateway
        // reads `model`/`provider` here as a client override.
        var createParams: [String: HermesValue] = ["source": .string("desktop")]
        if let stash = modelPickStash {
            createParams["model"] = .string(stash.model)
            if let provider = stash.provider {
                createParams["provider"] = .string(provider)
            }
            modelPickStash = nil
        }
        // The desktop ships the workspace it resolved for a fresh chat
        // (session-create-request.ts): a directory the user picked rides the
        // create as `cwd`, marked explicit so it outranks the profile own
        // terminal.cwd. An empty memory sends nothing and the gateway keeps
        // its own default.
        //
        // A folder picked for THIS conversation wins over the remembered
        // default; the remembered one stays the fallback for every other new
        // chat and is never rewritten by the pick.
        let remembered = SessionWorkspace.remembered(server: activeBaseURL?.absoluteString)
        let picked = (pendingWorkingDirectory ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let workspace = picked.isEmpty ? remembered : picked
        if !workspace.isEmpty {
            createParams["cwd"] = .string(workspace)
            createParams["cwd_explicit"] = .bool(true)
        }
        let created: HermesValue
        do {
            created = try await socket.call("session.create", params: createParams)
            pendingWorkingDirectory = nil
        } catch let failure {
            // A folder that was deleted or renamed makes the gateway refuse the
            // create (the cwd has to be an absolute path to a directory that
            // exists). The desktop sanitizes its cwd before it uses one; the
            // phone tries again without it, and blames the folder only when
            // that second attempt is the one that works.
            guard !workspace.isEmpty, Self.isServerRefusal(failure) else { throw failure }
            // The folder this conversation asked for is refused; it cannot
            // ride the retry either.
            pendingWorkingDirectory = nil
            createParams.removeValue(forKey: "cwd")
            createParams.removeValue(forKey: "cwd_explicit")
            do {
                created = try await socket.call("session.create", params: createParams)
            } catch {
                throw failure
            }
            if picked.isEmpty {
                // The remembered default is what the gateway refused, so it
                // is forgotten — the next new chat must not hit the same wall.
                SessionWorkspace.remember("", server: activeBaseURL?.absoluteString)
                lastError = "預設工作目錄 \(workspace) 已經不存在，已改用閘道器自己的預設工作目錄。"
            } else {
                // The pick belonged to this one conversation; the remembered
                // default is untouched.
                lastError = "工作目錄 \(workspace) 不存在或不是絕對路徑，已改用閘道器自己的預設工作目錄。"
            }
        }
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

    /// Reasoning stops when the turn's first text or tool event arrives.
    private func endReasoningIfNeeded() {
        if reasoningBegunAt != nil, reasoningEndedAt == nil { reasoningEndedAt = Date() }
    }

    private func finishTurn(turnID: String) {
        isStreaming = false
        activeToolCalls = []
        pendingReasoning = ""
        // The reasoning block's measured duration (the desktop's
        // ThinkingDisclosure): first delta to the first text/tool event, or
        // to the turn's end when reasoning ran all the way to it.
        if let begun = reasoningBegunAt,
           let index = turns.firstIndex(where: { $0.id == turnID }) {
            turns[index].reasoningDuration = max(0, (reasoningEndedAt ?? Date()).timeIntervalSince(begun))
        }
        reasoningBegunAt = nil
        reasoningEndedAt = nil
        if let index = turns.firstIndex(where: { $0.id == turnID }) {
            turns[index].isStreaming = false
        }
        // The gateway takes one queued prompt when the turn ends, so the
        // mirror follows it out.
        if !queuedPrompts.isEmpty { queuedPrompts.removeFirst() }
        // The desktop lights a finished row through its live busy→idle
        // edge; the phone has no cross-session state, so the list reloads
        // here and the gateway's watermark-derived flag (activity postdates
        // last_read_at) paints whatever finished in the background. The open
        // session's watermark is kept current first — the desktop keeps it
        // current while a session stays selected — so the reload does not
        // mark the chat just answered as unread.
        Task {
            if let session = sessions.first(where: { $0.id == currentSessionID }) {
                await setUnread(session, unread: false)
            }
            await loadSessions()
        }
    }

    func cancelStreaming() {
        streamTask?.cancel()
        streamTask = nil
        Task { await socket.cancel() }
        isStreaming = false
        activeToolCalls = []
        pendingReasoning = ""
        reasoningBegunAt = nil
        reasoningEndedAt = nil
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

    /// Answer an approval that a notification button raised. The parked
    /// prompt is gone when the app was relaunched while the notification was
    /// up, so the session the notification carried is the fallback address.
    func answerApprovalFromNotification(promptID: String, sessionID: String?, approve: Bool) async {
        let choice = approve ? "once" : "deny"
        if pendingPrompts.contains(where: { $0.id == promptID }) {
            await answerApproval(promptID: promptID, choice: choice)
            return
        }
        guard let sessionID, !sessionID.isEmpty else { return }
        _ = try? await socket.call(
            "approval.respond",
            params: [
                "session_id": .string(sessionID),
                "request_id": .string(promptID),
                "choice": .string(choice),
            ]
        )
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

    /// Raise the notification the desktop raises for a parked approval or
    /// clarify (the desktop's approval-request.ts and input-requests.ts).
    private func notifyPrompt(_ request: HermesGatewaySocket.ServerRequest) {
        let sessionID = request.params["session_id"]?.string
        switch request.method {
        case "approval":
            let summary = request.params["description"]?.string
                ?? request.params["command"]?.string
                ?? request.params["tool_name"]?.string
                ?? ""
            Task {
                await NotificationCoordinator.shared.dispatch(
                    kind: .approval,
                    title: "需要核准",
                    body: summary.isEmpty ? nil : summary,
                    sessionID: sessionID,
                    promptID: request.id,
                    approvalRequest: true
                )
            }
        case "clarify":
            Task {
                await NotificationCoordinator.shared.dispatch(
                    kind: .input,
                    title: "需要輸入",
                    body: "Hermes 正在等待你的回應。",
                    sessionID: sessionID
                )
            }
        default:
            break
        }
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
            endReasoningIfNeeded()
            turns[index].text += text

        case .reaction(let rowID, let reactions, let role):
            // The agent's reaction lands on its own row, which is not
            // necessarily the turn being streamed: find it by its durable
            // number, or fall back to the newest row of the role the event
            // names (a row this page never fetched keeps no number yet).
            if let target = turns.firstIndex(where: { $0.rowID == rowID }) {
                turns[target].reactions = reactions
            } else {
                let want: HermesRole = role == "user" ? .user : .assistant
                if let target = turns.lastIndex(where: { $0.role == want }) {
                    turns[target].reactions = reactions
                }
            }

        case .interimText(_, let text):
            // An interim comment seals the current segment as its own bubble.
            endReasoningIfNeeded()
            turns[index].text += text
            turns[index].text += "\n\n"

        case .reasoningDelta(_, let text):
            if reasoningBegunAt == nil { reasoningBegunAt = Date() }
            pendingReasoning += text
            turns[index].reasoning = pendingReasoning

        case .toolGenerating(let name):
            endReasoningIfNeeded()
            pendingToolName = name

        case .toolCallStart(let id, let name, let arguments):
            endReasoningIfNeeded()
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

        case .sessionInfo(let generation, let yolo, let approvalMode, let reportedID,
                          let liveModel, let liveProvider, let liveEffort, let liveEffortWire):
            if let generation, let sessionID = currentSessionID {
                executionGenerations[sessionID] = generation
            }
            // Attribute the bypass state to the conversation the gateway named,
            // not whatever happens to be open: a session.info can carry a
            // stored key other than the current one.
            let target = (reportedID?.isEmpty == false) ? reportedID! : currentSessionID
            if let yolo, let target {
                sessionYolo[target] = yolo
            }
            if let approvalMode, let target {
                sessionApprovalMode[target] = approvalMode
            }
            // The model pair and the reasoning state land the same way: the
            // gateway re-emits session.info after every write (the reasoning
            // pick included, methods_config_set.py::_set_reasoning), so this
            // is the live source the toolbar and the picker mark against.
            if let liveModel, let target, !liveModel.isEmpty {
                let previous = sessionLiveModels[target]
                sessionLiveModels[target] = SessionLiveModel(
                    model: liveModel,
                    provider: liveProvider ?? previous?.provider ?? ""
                )
            }
            if let liveEffort, let target {
                sessionLiveReasoning[target] = SessionLiveReasoning(
                    effort: liveEffort,
                    wire: liveEffortWire ?? sessionLiveReasoning[target]?.wire ?? ""
                )
            }

        case .error(let message):
            lastError = message
            Task {
                await NotificationCoordinator.shared.dispatch(
                    kind: .turnError,
                    title: "本輪失敗",
                    body: message,
                    sessionID: currentSessionID
                )
            }

        case .completed(let sessionID, let finalText):
            if let finalText, !finalText.isEmpty, turns[index].text.isEmpty {
                turns[index].text = finalText
            }
            let reply = (finalText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let body = reply.isEmpty ? "訊息已完成。" : String(reply.prefix(140))
            Task {
                await NotificationCoordinator.shared.dispatch(
                    kind: .turnDone,
                    title: "Hermes 已完成",
                    body: body,
                    sessionID: sessionID.isEmpty ? currentSessionID : sessionID
                )
            }
            NotificationCoordinator.shared.playCompletionSound()
            NotificationCoordinator.shared.playHaptic()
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
        _ = await loadModelProviders()
    }

    /// The gateway's model list, with the failure the settings page does not
    /// need but a sheet that shows an empty state and an error state does.
    ///
    /// `loadModelInfo` swallows the failure — the settings page only needs
    /// the list to be there — so the two answers cannot be told apart there.
    func loadModelProviders() async -> String? {
        do {
            let options = try await client.modelOptions()
            modelProviders = options.providers ?? []
            if selectedModelID == nil {
                selectedModelID = options.model
                selectedModelProvider = options.provider
            }
            return nil
        } catch {
            return Self.describe(error)
        }
    }

    /// The per-session approval-bypass switch — the desktop's per-session zap.
    ///
    /// `config.set` key `yolo` scoped to the live session
    /// (methods_config_set.py::_set_yolo): it flips this conversation's own
    /// flag and answers `{value: "1"|"0"}`. The global `approvals.mode` (the
    /// safety page) is a different write and stays untouched.
    @discardableResult
    func setSessionYolo(enabled: Bool) async -> Bool {
        var runtime = runtimeSessionID ?? ""
        if runtime.isEmpty, let stored = currentSessionID {
            runtime = await slashResume(sessionID: stored)?.runtime ?? ""
        }
        guard !runtime.isEmpty else {
            lastError = "還沒連線到這個對話，無法切換 YOLO。"
            return false
        }
        do {
            let result = try await socket.call("config.set", params: [
                "session_id": .string(runtime),
                "key": .string("yolo"),
                "value": .string(enabled ? "1" : "0"),
            ])
            let reported = result.object?["value"]?.string
            let on = reported == "1" || (reported == nil && enabled)
            if let target = currentSessionID {
                sessionYolo[target] = on
            }
            return on
        } catch {
            lastError = Self.describe(error)
            return false
        }
    }

    /// The settings page's switch: a profile-wide assignment over REST, the
    /// same door as the desktop's Settings → Model. Optimistic, and rolled
    /// back when the gateway refuses — a failed pick must not keep painting
    /// as if it landed.
    func selectModel(provider: String, model: String) async {
        let previousModel = selectedModelID
        let previousProvider = selectedModelProvider
        selectedModelID = model
        selectedModelProvider = provider
        do {
            try await client.setModel(provider: provider, model: model)
            modelInfo = try? await client.modelInfo()
        } catch {
            selectedModelID = previousModel
            selectedModelProvider = previousProvider
            lastError = Self.describe(error)
        }
    }

    /// The chat page's switch — the desktop ChatSurface's exact wire: a WS
    /// `config.set` on the live session, key `model`, value
    /// `"<model> --provider <provider>"`. The gateway owns persistence (a
    /// session pin unless it decides otherwise), so this never rewrites the
    /// profile default the way the settings page does.
    ///
    /// A session that is open but not resumed yet only carries its stored
    /// key, and `config.set` refuses those with 4001 — the resume comes
    /// first, the same read the fenced writes make. With no session at all
    /// the pick is stashed for `session.create` to carry, exactly like the
    /// desktop's composer pick.
    func switchModel(provider: String?, model: String, confirmed: Bool = false) async {
        guard !model.isEmpty else { return }
        let previousModel = selectedModelID
        let previousProvider = selectedModelProvider
        selectedModelID = model
        selectedModelProvider = provider
        var runtime = runtimeSessionID ?? ""
        if runtime.isEmpty, let stored = currentSessionID {
            runtime = await slashResume(sessionID: stored)?.runtime ?? ""
        }
        guard !runtime.isEmpty else {
            modelPickStash = ModelPick(provider: provider, model: model)
            return
        }
        var params: [String: HermesValue] = [
            "session_id": .string(runtime),
            "key": .string("model"),
            "value": .string(provider.map { "\(model) --provider \($0)" } ?? model),
        ]
        if confirmed {
            params["confirm_expensive_model"] = .bool(true)
        }
        do {
            let result = try await socket.call("config.set", params: params)
            let fields = result.object ?? [:]
            if fields["confirm_required"]?.bool == true {
                // The expensive-model guard: the pick did NOT land. The
                // desktop asks, then re-sends the same switch confirmed.
                selectedModelID = previousModel
                selectedModelProvider = previousProvider
                modelSwitchConfirm = ModelSwitchConfirm(
                    provider: provider, model: model,
                    message: fields["confirm_message"]?.string ?? "")
                return
            }
            if let target = currentSessionID, !model.isEmpty {
                // Paint the pick the same way the session.info report will:
                // the conversation's own model, not the profile default.
                sessionLiveModels[target] = SessionLiveModel(
                    model: model,
                    provider: provider ?? sessionLiveModels[target]?.provider ?? ""
                )
            }
            if fields["deferred"]?.bool == true {
                // A turn is streaming; the gateway stashed the pick for the
                // next turn start. The desktop's exact copy
                // (i18n zh-hant modelMenu.pickDeferred).
                slashNote("\(model) 將從你的下一則訊息開始生效")
            }
            modelPickStash = nil
        } catch {
            selectedModelID = previousModel
            selectedModelProvider = previousProvider
            slashNote(Self.describe(error))
        }
    }

    /// Re-send a confirmed expensive-model switch with the pick the alert
    /// carried. The question clears first and the data rides in as a
    /// parameter, so a dismissal race can never swallow the switch.
    func confirmModelSwitch(_ pending: ModelSwitchConfirm) {
        modelSwitchConfirm = nil
        Task { await switchModel(provider: pending.provider, model: pending.model, confirmed: true) }
    }

    /// The per-session thinking level — the desktop's composer reasoning
    /// pick and its `/reasoning` slash: a WS `config.set` on the live
    /// session, key `reasoning` (methods_config_set.py::_set_reasoning),
    /// which the gateway applies to the running agent and answers with a
    /// fresh `session.info`, so the report — not this write — is what
    /// repaints the level. The empty value is refused by the gateway, so
    /// "inherit" is the absence of a session override, not a level to write.
    @discardableResult
    func setSessionReasoning(effort: String) async -> Bool {
        guard !effort.isEmpty else { return false }
        var runtime = runtimeSessionID ?? ""
        if runtime.isEmpty, let stored = currentSessionID {
            runtime = await slashResume(sessionID: stored)?.runtime ?? ""
        }
        guard !runtime.isEmpty else {
            lastError = "還沒連線到這個對話，無法切換思考程度。"
            return false
        }
        do {
            _ = try await socket.call("config.set", params: [
                "session_id": .string(runtime),
                "key": .string("reasoning"),
                "value": .string(effort),
            ])
            if let target = currentSessionID {
                // The wire level is unknown until the report lands; clearing
                // it never shows a stale clamp for the new pick.
                sessionLiveReasoning[target] = SessionLiveReasoning(effort: effort, wire: "")
            }
            return true
        } catch {
            lastError = Self.describe(error)
            return false
        }
    }

    /// One row of the gateway's plugin manager (`plugins.list`, the legacy
    /// flat view the classic /plugins prints — contracts/tools_mcp_plugins.py).
    /// The HTTP desktop-plugin routes only serve on the webapp surface
    /// (web_server_surface.py), so the phone reads the same list the
    /// desktop's Plugins Hub reads, over the connection it already has.
    struct GatewayPluginRow: Hashable, Identifiable {
        var name: String
        var version: String
        var enabled: Bool
        var key: String?
        var toolCount: Int?
        var hookCount: Int?
        var commandCount: Int?
        var error: String?

        var id: String { key ?? name }
    }

    private(set) var pluginRows: [GatewayPluginRow] = []
    private(set) var pluginRowsError: String?
    private(set) var isLoadingPluginRows = false

    func loadPluginRows() async {
        isLoadingPluginRows = true
        defer { isLoadingPluginRows = false }
        try? await socket.connect()
        do {
            let result = try await socket.call("plugins.list", params: [:])
            guard let rows = result.object?["plugins"]?.array else {
                pluginRows = []
                pluginRowsError = nil
                return
            }
            pluginRows = rows.compactMap { rowValue in
                guard case .object(let fields) = rowValue else { return nil }
                guard let name = fields["name"]?.string, !name.isEmpty else { return nil }
                return GatewayPluginRow(
                    name: name,
                    version: fields["version"]?.string ?? "",
                    enabled: fields["enabled"]?.bool ?? false,
                    key: fields["key"]?.string,
                    toolCount: fields["tools"]?.number.flatMap { Int($0) },
                    hookCount: fields["hooks"]?.number.flatMap { Int($0) },
                    commandCount: fields["commands"]?.number.flatMap { Int($0) },
                    error: fields["error"]?.string
                )
            }
            pluginRowsError = nil
        } catch {
            pluginRowsError = Self.describe(error)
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

    /// The gateway refused the request itself — a transport failure is not the
    /// gateway's answer and says nothing about the working directory.
    static func isServerRefusal(_ error: Error) -> Bool {
        guard let hermes = error as? HermesError, case .server = hermes else { return false }
        return true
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
            let rewound = await slashMutate(operation: "rewind", payload: ["target_message_id": .number(Double(rowID))], sessionID: sessionID, reloadTranscript: true) != nil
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
                // The desktop's bare /model opens the model picker; the
                // state layer has no sheets, so the chat surface watches
                // this bump and presents it.
                modelPickerOpenRequest += 1
                return
            }
            // The same wire the picker takes: config.set on the live
            // session, no provider in the syntax — the gateway resolves it.
            await switchModel(provider: nil, model: name)

        case .steer(let text):
            await steerTurn(text)

        case .queue(let text):
            await queueTurn(text)

        case .usage:
            await showUsageReport()

        case .help:
            slashNote(Self.slashHelp)
        }
    }

    /// What the phone runs itself.
    static let slashHelp = """
    手機自己執行的指令：/stop 停止、/new 開新對話、/title 名稱、/undo [N] 撤銷、
    /retry 重試上一回合、/compress [--preview] [here N] 壓縮脈絡、/branch 分支、
    /model [模型名稱]（不帶名稱時開啟模型選單）、/steer <提示> 引導進行中的回合、
    /queue <提示> 排入下一回合、/usage 用量報告、/help。其餘指令由閘道器或模型處理，
    直接送出即可。
    """

    /// Steer the running turn.
    ///
    /// The desktop steers a busy session with `session.steer` and keeps the
    /// words for the next turn when there is no turn to steer — the gateway
    /// answers `rejected` when the turn ended before the steer landed.
    private func steerTurn(_ text: String?) async {
        guard let text, !text.isEmpty else {
            slashNote("用法：/steer <提示>")
            return
        }
        let preview = Self.slashPreview(text)
        // The steer reaches the running turn and addresses the runtime id: the
        // stored key is refused with 4001. The gateway also wants the execution
        // generation of the turn it corrects.
        if isStreaming, let sessionID = runtimeSessionID,
           let generation = executionGenerations[sessionID],
           await steerRunningTurn(sessionID: sessionID, generation: generation, text: text) {
            slashNote("引導已排入佇列 — 將在下一次工具呼叫後送達：「\(preview)」")
            return
        }
        guard let sessionID = await runtimeIDForSessionCall() else {
            slashNote("這個對話還沒有開始，先送一則訊息再引導。")
            return
        }
        switch await queuePrompt(text, sessionID: sessionID) {
        case .queued:
            // A running turn that could not be steered lost the race with its
            // own end; the words wait for the next turn either way.
            if isStreaming {
                slashNote("引導遭拒 — 沒有進行中的回合，已排入下一回合")
            } else {
                slashNote("目前沒有進行中的回合 — 已排入下一回合：「\(preview)」")
            }
        case .ran:
            // The turn ended between the two attempts, so the gateway ran the
            // message at once: nothing waits in the queue and the reply comes
            // back as a turn of its own.
            await adoptRunningTurn()
            slashNote("這輪已結束，訊息直接送出。")
        case .applied:
            slashNote("引導已送達。")
        case .rejected:
            slashNote("無法將訊息排入佇列")
        case nil:
            slashNote("無法將訊息排入佇列")
        }
    }

    /// Hand a steer to the running turn.
    ///
    /// `session.steer` (gateway/session_busy_controls.py) answers `queued`
    /// when the agent latched the text and `rejected` when the turn ended
    /// before it landed.
    private func steerRunningTurn(sessionID: String, generation: Int, text: String) async -> Bool {
        do {
            let result = try await socket.call("session.steer", params: [
                "session_id": .string(sessionID),
                "text": .string(text),
                "execution_generation": .number(Double(generation)),
            ])
            return result.object?["status"]?.string == "queued"
        } catch {
            return false
        }
    }

    /// Queue a prompt for the next turn.
    ///
    /// The desktop's composer queue for a canonical session is the owner's
    /// durable FIFO: a queued admission on `prompt.submit`, which the gateway
    /// runs when the current turn ends.
    private func queueTurn(_ text: String?) async {
        guard let text, !text.isEmpty else {
            slashNote("\(queuedPrompts.count) 則排隊訊息")
            return
        }
        guard let sessionID = await runtimeIDForSessionCall() else {
            slashNote("這個對話還沒有開始，先送一則訊息再排入佇列。")
            return
        }
        switch await queuePrompt(text, sessionID: sessionID) {
        case .queued:
            slashNote("已排入佇列：「\(Self.slashPreview(text))」")
        case .ran:
            // The session was idle, so the gateway ran the message at once:
            // nothing waits in the queue, and the phone has to follow that
            // turn — the socket's events are a broadcast, so a turn nobody
            // listens to is lost.
            await adoptRunningTurn()
            slashNote("這輪已結束，訊息直接送出。")
        case .applied:
            slashNote("訊息已引導進目前這一輪。")
        case .rejected:
            slashNote("無法將訊息排入佇列")
        case nil:
            slashNote("無法將訊息排入佇列")
        }
    }

    /// Hand a prompt to the gateway's queue.
    ///
    /// The receipt is the answer, and the gateway's contract for
    /// `prompt.submit` names four statuses
    /// (tui_gateway/contracts/prompt_voice.py:54-82): `queued` — the row is
    /// waiting in the owner's FIFO, with an admission id only when it was
    /// admitted into the OWNER's ledger (tui_gateway/methods_prompt.py:778) —
    /// `streaming` — the session was idle, so the gateway ran the prompt at
    /// once (tui_gateway/methods_prompt.py:1011) — and `steered` /
    /// `redirected`, where the gateway applied the text to the running turn.
    private func queuePrompt(_ text: String, sessionID: String) async -> QueueOutcome? {
        do {
            let result = try await socket.call("prompt.submit", params: [
                "session_id": .string(sessionID),
                "text": .string(text),
                "queued": .bool(true),
            ])
            let outcome = Self.readQueueReceipt(result)
            // Only a row the gateway calls queued belongs in the mirror.
            if outcome == .queued { queuedPrompts.append(text) }
            return outcome
        } catch {
            return nil
        }
    }

    /// What the gateway did with a queued submit.
    ///
    /// The receipt is the answer, and the gateway's contract for
    /// `prompt.submit` names four statuses
    /// (tui_gateway/contracts/prompt_voice.py:54-82): `queued` — the row
    /// waits in the owner's FIFO, with an admission id only when it was
    /// admitted into the OWNER's ledger (tui_gateway/methods_prompt.py:778) —
    /// `streaming` — the session was idle, so the gateway ran the prompt at
    /// once (tui_gateway/methods_prompt.py:1011) — and `steered` /
    /// `redirected`, where the gateway applied the text to the running turn.
    private enum QueueOutcome {
        /// The row waits in the gateway's FIFO.
        case queued
        /// The gateway ran the message right away.
        case ran
        /// The gateway applied the message to the running turn.
        case applied
        /// The gateway refused it.
        case rejected
    }

    /// Read the gateway's answer to a queued submit.
    ///
    /// The status is the answer; the admission id is not — it rides along only
    /// when the row was admitted into the OWNER's ledger
    /// (tui_gateway/methods_prompt.py:778), and a gateway that owns the
    /// session queues the row in place and answers the status alone
    /// (tui_gateway/session_auto_continue.py:400-455).
    private static func readQueueReceipt(_ result: HermesValue) -> QueueOutcome {
        switch result.object?["status"]?.string ?? "" {
        case "queued": return .queued
        case "streaming": return .ran
        case "steered", "redirected": return .applied
        default: return .rejected
        }
    }

    /// Hand a message to the gateway's queue while a turn is running.
    ///
    /// The gateway owns the queue: it holds the message until the running
    /// turn ends and then runs it once, in FIFO order. The phone keeps a
    /// mirror of what it queued so the composer can show the list.
    private func queueBusyPrompt(text: String, images: [PendingImage], files: [String]) async {
        guard let sessionID = await runtimeIDForSessionCall() else {
            slashNote("這個對話還沒有開始，訊息沒有排進佇列。")
            return
        }
        do {
            // The attachments go up first: the gateway claims the session's
            // attached images into the queued envelope
            // (tui_gateway/session_auto_continue.py:415-420).
            for image in images {
                _ = try await socket.call(
                    "image.attach_bytes",
                    params: [
                        "session_id": .string(sessionID),
                        "content_base64": .string(image.jpegData.base64EncodedString()),
                        "filename": .string(image.filename),
                    ]
                )
            }
            var prompt = text
            for path in files {
                let result = try await socket.call(
                    "file.attach",
                    params: ["session_id": .string(sessionID), "path": .string(path)]
                )
                if let reference = result.object?["ref_text"]?.string, !reference.isEmpty {
                    prompt += prompt.isEmpty ? reference : " " + reference
                }
            }
            let result = try await socket.call("prompt.submit", params: [
                "session_id": .string(sessionID),
                "text": .string(prompt),
                "queued": .bool(true),
            ])
            let outcome = Self.readQueueReceipt(result)
            guard outcome != .rejected else {
                slashNote("無法將訊息排入佇列")
                return
            }
            pendingImages.removeAll { images.contains($0) }
            pendingFiles.removeAll { files.contains($0) }
            draft = ""
            switch outcome {
            case .queued:
                queuedPrompts.append(prompt)
                slashNote("已排入佇列：「\(Self.slashPreview(prompt))」")
            case .ran:
                // The turn ended between the tap and the submit, so the
                // gateway ran the message right away: nothing is queued and
                // the reply comes back as a turn of its own.
                await adoptRunningTurn()
            case .applied:
                // The gateway steered the running turn with it, so the text
                // joins the turn that is already running.
                slashNote("訊息已引導進目前這一輪。")
            case .rejected:
                slashNote("無法將訊息排入佇列")
            }
        } catch {
            slashNote("無法將訊息排入佇列")
        }
    }

    /// Follow a turn the gateway started on its own.
    ///
    /// The busy queue races the end of the running turn: the gateway may
    /// answer a queued submit by running the message right away
    /// (tui_gateway/methods_prompt.py:1011 answers "streaming"). The phone
    /// did not start that turn, so it attaches to it here — the same tail the
    /// normal path runs after its own submit.
    private func adoptRunningTurn() async {
        let assistant = HermesTurn(id: UUID().uuidString, role: .assistant)
        turns.append(assistant)
        isStreaming = true
        activeToolCalls = []
        let events = await socket.events()
        let consumer = Task { [weak self] in
            guard let self else { return }
            for await event in events {
                self.apply(event, turnID: assistant.id)
                if case .completed = event { break }
            }
        }
        streamTask = Task { [weak self] in
            guard let self else { return }
            await withTaskCancellationHandler {
                await consumer.value
            } onCancel: {
                consumer.cancel()
            }
            self.finishTurn(turnID: assistant.id)
            await self.fillTurnFromTranscript(turnID: assistant.id)
        }
    }

    /// The gateway's usage report for the last turn.
    ///
    /// The desktop sends `/usage` through `slash.exec` and renders what the
    /// gateway answers — the owner's own report, the same one the CLI shows.
    private func showUsageReport() async {
        guard let sessionID = await runtimeIDForSessionCall() else {
            slashNote("這個對話還沒有開始，先送一則訊息再看用量。")
            return
        }
        do {
            let result = try await socket.call("slash.exec", params: [
                "session_id": .string(sessionID),
                "command": .string("usage"),
            ])
            let output = result.object?["output"]?.string ?? ""
            slashNote(output.isEmpty ? "/usage：沒有輸出" : output)
        } catch {
            slashNote("無法取得用量報告：\(Self.describe(error))")
        }
    }

    /// The runtime id for a session-scoped call.
    ///
    /// `prompt.submit` and `slash.exec` address the runtime id; the stored key
    /// is refused with 4001. A conversation that has not run yet still has one
    /// — attaching to it resumes the session.
    private func runtimeIDForSessionCall() async -> String? {
        if let runtimeSessionID { return runtimeSessionID }
        guard let stored = currentSessionID else { return nil }
        do {
            let runtime = try await attach(storedSessionID: stored)
            runtimeSessionID = runtime
            return runtime
        } catch {
            return nil
        }
    }

    /// The clipped text a queue or steer notice shows.
    ///
    /// The desktop clips it to fifty characters (slash-session-commands.ts).
    static func slashPreview(_ text: String) -> String {
        let limit = 50
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }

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
    ///
    /// Answers with the gateway's receipt on a write that landed, nil on one
    /// it refused — a branch needs the receipt's child id, the rest only need
    /// the fact that the cut happened.
    @discardableResult
    private func slashMutate(
        operation: String,
        payload: [String: HermesValue],
        sessionID: String,
        reloadTranscript: Bool
    ) async -> HermesValue? {
        var receipt: HermesValue?
        do {
            // The revision and the generation a write is fenced by come off one
            // session.resume — the same read the gateway's own mutation path
            // makes (gateway_mutations.py). The REST snapshot can carry a null
            // generation, and a rewind or a compression presented without one is
            // refused, so the resume is the source of record here.
            guard let resume = await slashResume(sessionID: sessionID) else {
                slashNote("讀不到這個對話的目前狀態，沒有可寫入的版本。")
                return nil
            }
            receipt = try await socket.sessionMutate(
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
        } catch {
            let described = Self.describe(error)
            lastError = described
            slashNote(operation + " 沒有完成：" + described)
        }
        if reloadTranscript {
            await refreshTranscript()
        }
        return receipt
    }

    /// The revision and execution generation a slash mutation is fenced by.
    ///
    /// Both come off one session.resume, the read the gateway's own mutation
    /// path makes, so the pair can never disagree. Nil when the session cannot
    /// be resumed.
    private func slashResume(sessionID: String) async -> (revision: Int, generation: Int?, runtime: String)? {
        await resumeKey(currentSessionID ?? sessionID)
    }

    /// The fence pair for one stored session key, off a session.resume of
    /// that key itself — a conversation outside the open one is fenced the
    /// same way (branching a listed conversation).
    private func resumeKey(_ key: String) async -> (revision: Int, generation: Int?, runtime: String)? {
        // session.resume addresses the durable session key, not the runtime id a
        // live turn mints — the two are never the same, and a stored-key resume
        // is what opens a session in the first place (attach does the same). The
        // reply's session_id is the runtime id a session-scoped write must use,
        // so a conversation opened but never run still gets one.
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

    // MARK: - Message-level operations

    /// Rewrite a user turn and resend it.
    ///
    /// The desktop's edit is a cut plus a resend: the turn's own row is named
    /// and the owner rewinds to it under the revision fence, then the new text
    /// goes out as an ordinary turn
    /// (apps/desktop/src/api/canonical-protocol.ts splitRewindSubmit). A live
    /// turn is interrupted first, not waited out — the desktop's fast edit
    /// interrupts instead of racing the busy refusal
    /// (use-prompt-actions/index.ts:784; rewind.ts runRewindSubmit). A turn
    /// the gateway never numbered never reached the transcript: there is
    /// nothing to cut, so the bubble is replaced and the text goes out
    /// plainly — the failed-turn path of rewind.ts planEdit.
    func editTurn(turnID: String, newText: String) async {
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let index = turns.firstIndex(where: { $0.id == turnID }),
              turns[index].role == .user else { return }
        // The desktop's planEdit sends nothing when the text is unchanged.
        guard turns[index].text.trimmingCharacters(in: .whitespacesAndNewlines) != text else { return }
        // A live turn is interrupted before any cut or resubmit — the
        // desktop's fast edit interrupts instead of racing the busy refusal
        // (use-prompt-actions/index.ts:784). Waiting it out would make an
        // edit during streaming impossible, and send() refuses while busy.
        if isStreaming { await interruptTurn() }
        guard let rowID = turns[index].rowID else {
            // The transcript is the authority on whether the row exists: a
            // turn interrupted mid-send may already be stored by the time
            // the interrupt lands, so learn the row before giving up on it.
            // The index stays valid — neither the interrupt nor the rebind
            // adds or removes a row.
            await rebindDurableRowIDs()
            if let durable = turns[index].rowID {
                await resendAfterRewind(rowID: durable, text: text, failureNote: "這個對話還沒有存到閘道器上，無法編輯。")
                return
            }
            // Nothing reached the gateway: replace the bubble and resubmit.
            // The reply that never formed goes with it — an empty assistant
            // turn left behind would spin forever.
            if index + 1 < turns.count, turns[index + 1].role == .assistant,
               turns[index + 1].text.isEmpty, turns[index + 1].toolCalls.isEmpty {
                turns.remove(at: index + 1)
            }
            turns.remove(at: index)
            await send(text)
            return
        }
        await resendAfterRewind(rowID: rowID, text: text, failureNote: "這個對話還沒有存到閘道器上，無法編輯。")
    }

    /// The shared cut-and-resend of edit and regenerate: a fenced rewind,
    /// then the text goes out as an ordinary turn. A refused cut leaves the
    /// transcript as it was, so the resend would duplicate the turn — it is
    /// skipped, and the refusal already shown.
    private func resendAfterRewind(rowID: Int, text: String, failureNote: String) async {
        guard let sessionID = currentSessionID ?? runtimeSessionID else {
            slashNote(failureNote)
            return
        }
        let rewound = await slashMutate(
            operation: "rewind",
            payload: ["target_message_id": .number(Double(rowID))],
            sessionID: sessionID,
            reloadTranscript: true
        ) != nil
        guard rewound else { return }
        draft = ""
        await send(text)
    }

    /// Ask the agent to answer a turn again.
    ///
    /// The desktop's reload is a cut-and-resend aimed at the user row that
    /// produced the reply: the gateway archives that turn and everything after
    /// it, then the same text goes out again (rewind.ts planReload; the owner
    /// path turns the cut into a fenced rewind through
    /// canonical-protocol.ts splitRewindSubmit). The cut aims at the user turn
    /// before the tapped reply, because the gateway's rewind only accepts a
    /// live human row (gateway_chat_commands.py _user_turns). A reply that
    /// never formed, under a user turn the gateway never numbered, resubmits
    /// plainly — the failed-turn path of planReload; a reply with content
    /// would be lost by a cut the gateway cannot aim, so it refuses.
    func regenerateTurn(turnID: String) async {
        guard let index = turns.firstIndex(where: { $0.id == turnID }),
              turns[index].role == .assistant else { return }
        guard let priorIndex = turns[..<index].lastIndex(where: { $0.role == .user }) else {
            slashNote("找不到要重試的那一回合。")
            return
        }
        let user = turns[priorIndex]
        let text = user.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            slashNote("那一回合沒有可以重送的文字。")
            return
        }
        // Interrupt before cutting, as the desktop does: a live reply is
        // cut, not waited out — and the user row may already be stored by
        // the time the interrupt lands.
        if isStreaming { await interruptTurn() }
        guard let rowID = turns[priorIndex].rowID else {
            await rebindDurableRowIDs()
            guard turns[priorIndex].role == .user else { return }
            guard let durable = turns[priorIndex].rowID else {
                // The user turn never reached the gateway. Only an answer that
                // never formed is replaced by a plain resubmit. Both bubbles go:
                // resubmitting appends a fresh user turn, and keeping the old
                // one would show the same prompt twice.
                let reply = turns[index]
                guard reply.text.isEmpty, reply.toolCalls.isEmpty else {
                    slashNote("那一回合還沒有存到閘道器上，無法安全地重試。")
                    return
                }
                turns.remove(at: index)
                turns.remove(at: priorIndex)
                await send(text)
                return
            }
            await resendAfterRewind(rowID: durable, text: text, failureNote: "這個對話還沒有存到閘道器上，無法重試。")
            return
        }
        await resendAfterRewind(rowID: rowID, text: text, failureNote: "這個對話還沒有存到閘道器上，無法重試。")
    }

    /// Whether a cut at this turn would archive a later user turn — the
    /// desktop asks before such a deep cut (rewind.ts confirmIfDeepCut;
    /// laterVisibleUserTurns counts visible user rows, persisted or not).
    func hasUserTurnsAfter(turnID: String) -> Bool {
        guard let index = turns.firstIndex(where: { $0.id == turnID }) else { return false }
        return turns.suffix(from: index + 1).contains { $0.role == .user }
    }

    // MARK: - Reactions

    /// Set or retract the phone user's reaction on a message (RPC
    /// message.react; tui_gateway/methods_session.py:1216).
    ///
    /// Tapback semantics are the gateway's: one reaction per author, the
    /// same emoji again retracts, nil clears. A row the gateway never
    /// numbered is named by its role instead — the gateway then reacts to
    /// the newest live row of that role, which is how a message that is
    /// still streaming gets its reaction (the contract's newest_role). The
    /// reply carries the row's full reaction list and replaces the local
    /// one; the desktop paints first and persists behind, the phone waits
    /// for the write so the list cannot drift from the gateway's.
    func reactToMessage(turnID: String, emoji: String?) async {
        guard let index = turns.firstIndex(where: { $0.id == turnID }) else { return }
        let turn = turns[index]
        // The runtime id, resolved the way a fenced write resolves it: a
        // live turn already carries one, an opened-but-unrun session mints
        // one through session.resume.
        let runtime: String?
        if let live = runtimeSessionID {
            runtime = live
        } else {
            runtime = await slashResume(sessionID: currentSessionID ?? "")?.runtime
        }
        guard let runtime else {
            slashNote("這個對話還沒有連上閘道器，無法加回應。")
            return
        }
        var params: [String: HermesValue] = [
            "session_id": .string(runtime),
            "author": .string("user")
        ]
        params["emoji"] = emoji.map { .string($0) } ?? .null
        if let rowID = turn.rowID {
            params["row_id"] = .number(Double(rowID))
        } else if turn.role == .user || turn.role == .assistant,
                  // The newest row of the turn's own role — a reply streams
                  // in after its user turn, so "the last turn" is not the
                  // test; the gateway resolves the role's newest row itself
                  // (the desktop reaches any unnumbered message this way).
                  turns.last(where: { $0.role == turn.role })?.id == turn.id {
            params["newest_role"] = .string(turn.role == .user ? "user" : "assistant")
        } else {
            slashNote("這則訊息還沒有存到閘道器上，無法加回應。")
            return
        }
        do {
            let result = try await socket.call("message.react", params: params)
            guard case .object(let fields) = result, let list = fields["reactions"]?.array else { return }
            let parsed: [HermesReaction] = list.compactMap { item in
                guard let obj = item.object, let emoji = obj["emoji"]?.string else { return nil }
                return HermesReaction(
                    emoji: emoji,
                    author: obj["author"]?.string ?? "user",
                    at: obj["at"]?.number
                )
            }
            // The transcript can be replaced while the write is in flight (a
            // compression reload, a branch opening another conversation):
            // re-find the row by its local id and let the write go when it
            // is gone — the gateway holds the reaction either way, and a
            // reload shows it.
            guard let target = turns.firstIndex(where: { $0.id == turnID }) else { return }
            turns[target].reactions = parsed
            lastError = nil
        } catch {
            let described = Self.describe(error)
            lastError = described
            slashNote("回應沒有加上：" + described)
        }
    }

    /// Branch the conversation from a turn.
    ///
    /// The message-level branch names the row it copies through, unlike the
    /// session-level one that copies everything
    /// (apps/desktop/src/api/canonical-protocol.test.ts:257).
    func branchFromTurn(rowID: Int) async {
        guard let sessionID = currentSessionID ?? runtimeSessionID else {
            slashNote("這個對話還沒有存到閘道器上，無法分支。")
            return
        }
        guard let receipt = await slashMutate(
            operation: "branch",
            payload: ["through_message_id": .number(Double(rowID))],
            sessionID: sessionID,
            reloadTranscript: false
        ) else { return }
        let child = receipt.object?["branched_session_id"]?.string
        await loadSessions()
        guard let child else {
            slashNote("已送出分支，但閘道器沒有回傳新對話的代號。")
            return
        }
        // The receipt's child is a stored conversation now; opening it is what
        // the desktop does with a branch result (canonical-protocol.ts maps
        // the receipt onto the child's own session state).
        await openSession(SessionInfo(id: child))
    }

    /// Branch a listed conversation: the session-level branch copies the
    /// transcript as it stands through the same `session.mutate` branch
    /// operation the desktop's branchStoredSession uses, then opens the
    /// child. Any listed conversation can be branched, not only the open
    /// one — the resume addresses the target's own stored key.
    @discardableResult
    func branchSession(_ session: SessionInfo) async -> Bool {
        guard let resume = await resumeKey(session.id) else {
            lastError = "讀不到這個對話的目前狀態，沒有可分支的版本。"
            return false
        }
        do {
            let receipt = try await socket.sessionMutate(
                sessionID: resume.runtime,
                identity: SessionMutationIdentity(
                    requestID: UUID().uuidString.lowercased(),
                    expectedRevision: resume.revision,
                    expectedGeneration: resume.generation
                ),
                operation: "branch",
                payload: [:]
            )
            guard let child = receipt.object?["branched_session_id"]?.string, !child.isEmpty else {
                lastError = "已送出分支，但閘道器沒有回傳新對話的代號。"
                return false
            }
            lastError = nil
            await loadSessions()
            await openSession(SessionInfo(id: child))
            return true
        } catch {
            lastError = Self.describe(error)
            return false
        }
    }

    /// Re-read the transcript after a write that changed it. The transcript
    /// endpoint is addressed by the stored session key, not the runtime id.
    private func refreshTranscript() async {
        // A reload restores dismissed tool rows (desktop tool-dismiss.ts).
        dismissedToolRows = []
        guard let sessionID = currentSessionID else { return }
        guard let response = try? await client.sessionMessages(
            id: sessionID,
            limit: 200,
            order: "latest"
        ) else { return }
        turns = HermesTurn.transcript(from: response.messages ?? [])
        // The reload replaces the window: the "show earlier" state belongs
        // to the fresh page, not the one that was replaced (an edit or a
        // regeneration lands here).
        hasOlderMessages = response.pagination?.hasMore == true
        transcriptNextCursor = response.pagination?.nextCursor
    }

    /// Prepend the page of history before the loaded window — the desktop's
    /// "show earlier" (thread/list.tsx TranscriptEdgeButton; the gateway
    /// pages the transcript backward with `before_cursor`,
    /// persistence/.../transcript_paging.py). The cursor read carries no
    /// offset and no order, the way the desktop's wrapper sends it
    /// (api/sessions.ts). The scroll anchor stays with the caller: it knows
    /// which row the reader was at.
    func loadOlderMessages() async {
        guard currentSessionID != nil, !isLoadingOlderMessages, hasOlderMessages,
              let cursor = transcriptNextCursor else { return }
        isLoadingOlderMessages = true
        defer { isLoadingOlderMessages = false }
        guard let sessionID = currentSessionID else { return }
        do {
            let response = try await client.sessionMessages(
                id: sessionID, limit: 200, beforeCursor: cursor
            )
            let older = HermesTurn.transcript(from: response.messages ?? [])
            hasOlderMessages = response.pagination?.hasMore == true
            transcriptNextCursor = response.pagination?.nextCursor
            guard !older.isEmpty else { return }
            turns.insert(contentsOf: older, at: 0)
            lastError = nil
        } catch {
            lastError = Self.describe(error)
        }
    }
}
