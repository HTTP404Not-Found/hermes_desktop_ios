import Foundation

// MARK: - Loose record

/// A JSON object read leniently.
///
/// The gateway is not consistent about field names or shapes across
/// endpoints: `schedule` is a cron string in one place and an object in
/// another, `repeat` is an object, `home_channel` is an object, and a few
/// records arrive with either `snake_case` or `camelCase` keys. Every lookup
/// here takes the spellings it accepts and returns the first one present.
struct AutoRecord: Decodable {
    var fields: [String: FlexibleValue]

    init(from decoder: Decoder) throws {
        fields = try [String: FlexibleValue](from: decoder)
    }

    init(fields: [String: FlexibleValue]) {
        self.fields = fields
    }

    func value(_ keys: [String]) -> FlexibleValue? {
        for key in keys {
            if let value = fields[key] { return value }
        }
        return nil
    }

    func value(_ keys: String...) -> FlexibleValue? {
        value(keys)
    }

    func string(_ keys: String...) -> String? {
        guard let value = value(keys) else { return nil }
        if let text = value.string {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = value.number {
            return number == number.rounded() ? String(Int(number)) : String(number)
        }
        return nil
    }

    func bool(_ keys: String..., fallback: Bool = false) -> Bool {
        guard let value = value(keys) else { return fallback }
        if let flag = value.bool { return flag }
        if let text = value.string {
            switch text.lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: break
            }
        }
        if let number = value.number { return number != 0 }
        return fallback
    }

    func int(_ keys: String...) -> Int? {
        guard let value = value(keys) else { return nil }
        if let number = value.number { return Int(number) }
        if let text = value.string, let parsed = Int(text) { return parsed }
        return nil
    }

    func list(_ keys: String...) -> [String] {
        guard let value = value(keys) else { return [] }
        if let array = value.array {
            return array.compactMap { item -> String? in
                if let text = item.string { return text }
                if let number = item.number { return String(number) }
                return nil
            }
        }
        if let text = value.string {
            return text
                .split(whereSeparator: { $0 == "," || $0 == "，" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        }
        return []
    }

    func date(_ keys: String...) -> Date? {
        guard let value = value(keys) else { return nil }
        return AutoRecord.moment(value)
    }

    func record(_ keys: String...) -> AutoRecord? {
        guard let object = value(keys)?.object else { return nil }
        return AutoRecord(fields: object)
    }

    func records(_ keys: String...) -> [AutoRecord] {
        guard let array = value(keys)?.array else { return [] }
        return array.compactMap { $0.object.map(AutoRecord.init(fields:)) }
    }

    /// The gateway sends a timestamp as ISO-8601, as epoch seconds or as epoch
    /// milliseconds, depending on the endpoint.
    static func moment(_ value: FlexibleValue) -> Date? {
        if let number = value.number {
            return Date(timeIntervalSince1970: number > 1e11 ? number / 1000 : number)
        }
        guard let text = value.string else { return nil }
        return HermesCoding.date(from: text)
    }

}

// MARK: - Routine

/// One scheduled job. The gateway's routine record carries polymorphic
/// fields, so each is read through `AutoRecord` rather than a strict
/// `Codable` shape.
struct AutoRoutine: Identifiable, Hashable {
    var id: String
    var name: String
    var prompt: String
    var scheduleExpression: String
    var scheduleDisplay: String
    var scheduleKind: String?
    var enabled: Bool
    var deliver: String?
    var model: String?
    var provider: String?
    var skills: [String]
    var script: String?
    var noAgent: Bool
    var profile: String?
    var state: String?
    var repeatTimes: Int?
    var repeatCompleted: Int?
    var catchUp: Bool?
    var contextFrom: [String]
    var lastRunAt: Date?
    var lastStatus: String?
    var lastError: String?
    var lastDeliveryError: String?
    var lastRunSilent: Bool
    var failureStreak: Int
    var nextRunAt: Date?
    var execution: AutoExecution?

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        let identifier = raw.string("id") ?? ""
        id = identifier.isEmpty ? UUID().uuidString : identifier
        name = raw.string("name") ?? id
        prompt = raw.string("prompt") ?? ""

        let schedule = raw.record("schedule")
        if let schedule {
            // An interval job carries minutes instead of an expression; the
            // scheduler's own words for it are what the user wrote.
            scheduleExpression = schedule.string("expr", "expression", "cron", "value")
                ?? schedule.int("minutes").map { AutoInterval.phrase(minutes: $0) }
                ?? ""
            scheduleDisplay = schedule.string("display", "label") ?? ""
            scheduleKind = schedule.string("kind", "type")
        } else {
            scheduleExpression = raw.string("schedule") ?? ""
            scheduleDisplay = ""
            scheduleKind = nil
        }
        if scheduleDisplay.isEmpty {
            scheduleDisplay = raw.string("schedule_display", "scheduleDisplay")
                ?? (scheduleExpression.isEmpty ? "" : scheduleExpression)
        }
        if scheduleDisplay.isEmpty { scheduleDisplay = "未排程" }

        enabled = raw.bool("enabled", fallback: true)
        deliver = raw.string("deliver")
        model = raw.string("model")
        provider = raw.string("provider")
        var listed = raw.list("skills")
        if let single = raw.string("skill"), !single.isEmpty { listed.append(single) }
        skills = listed
        script = raw.string("script")
        noAgent = raw.bool("no_agent", "noAgent")
        profile = raw.string("profile")
        state = raw.string("state")

        let repeatRecord = raw.record("repeat")
        repeatTimes = repeatRecord?.int("times") ?? raw.int("repeat")
        repeatCompleted = repeatRecord?.int("completed")
        catchUp = raw.value("catch_up", "catchUp").map { _ in raw.bool("catch_up", "catchUp") }
        contextFrom = raw.list("context_from", "contextFrom")

        lastRunAt = raw.date("last_run_at", "lastRunAt")
        lastStatus = raw.string("last_status", "lastStatus")
        lastError = raw.string("last_error", "lastError")
        lastDeliveryError = raw.string("last_delivery_error", "lastDeliveryError")
        lastRunSilent = raw.bool("last_run_silent", "lastRunSilent")
        failureStreak = raw.int("failure_streak", "failureStreak") ?? 0
        nextRunAt = raw.date("next_run_at", "nextRunAt")
        execution = raw.record("latest_execution", "latestExecution").map(AutoExecution.init(record:))
    }

    /// The shared model the store keeps, used when the store already holds
    /// the routines.
    init(job: CronJob) {
        id = job.id
        name = job.displayName
        prompt = job.prompt ?? ""
        // An interval job stores its cadence as a number of minutes; the
        // scheduler's own words for it are what the user wrote.
        if job.scheduleKind == "interval" {
            scheduleExpression = job.schedule
                .flatMap { Double($0) }
                .map { AutoInterval.phrase(minutes: Int($0)) }
                ?? job.schedule
                ?? ""
        } else {
            scheduleExpression = job.schedule ?? ""
        }
        scheduleDisplay = job.displaySchedule
        scheduleKind = nil
        enabled = job.enabled ?? true
        deliver = job.deliver
        model = job.model
        provider = job.provider
        skills = job.skills ?? (job.skill.map { [$0] } ?? [])
        script = job.script
        noAgent = job.noAgent ?? false
        profile = job.profile
        state = job.state
        scheduleKind = job.scheduleKind
        repeatTimes = job.repeatTimes
        repeatCompleted = job.repeatCompleted
        catchUp = job.catchUp
        contextFrom = job.contextFrom ?? []
        lastRunAt = job.lastRunAt
        lastStatus = job.lastStatus
        lastError = job.lastError
        lastDeliveryError = job.lastDeliveryError
        lastRunSilent = job.lastRunSilent ?? false
        failureStreak = job.failureStreak ?? 0
        nextRunAt = job.nextRunAt
        execution = nil
    }
}

/// The newest attempt the scheduler recorded for a routine.
struct AutoExecution: Hashable {
    var id: String
    var status: String?
    var deliveryOutcome: String?
    var error: String?
    var claimedAt: Date?

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        id = raw.string("id") ?? ""
        status = raw.string("status")
        deliveryOutcome = raw.string("delivery_outcome", "deliveryOutcome")
        error = raw.string("error")
        claimedAt = raw.date("claimed_at", "claimedAt")
    }
}

enum AutoRoutineStatus: String {
    case running, failed, notDelivered, overdue, paused, finished, scheduled
}

extension AutoRoutine {
    var status: AutoRoutineStatus {
        let stateText = (state ?? "").lowercased()
        if stateText.contains("running") { return .running }

        let statusText = (lastStatus ?? "").lowercased()
        if ["failed", "error", "failure"].contains(statusText) { return .failed }
        if let lastError, !lastError.isEmpty { return .failed }
        if ["not_delivered", "delivery_failed", "undelivered"].contains(statusText) { return .notDelivered }
        if let lastDeliveryError, !lastDeliveryError.isEmpty { return .notDelivered }
        if !enabled { return .paused }
        if let nextRunAt, nextRunAt < Date() { return .overdue }
        if ["success", "succeeded", "completed", "ok"].contains(statusText) { return .finished }
        return .scheduled
    }

    var statusLabel: String {
        switch status {
        case .running: return "執行中"
        case .failed: return "失敗"
        case .notDelivered: return "未送達"
        case .overdue: return "逾期"
        case .paused: return "已暫停"
        case .finished: return "已完成"
        case .scheduled: return "已排程"
        }
    }

    var statusChipKind: StatusChip.Kind {
        switch status {
        case .running: return .running
        case .failed: return .danger
        case .notDelivered: return .warning
        case .overdue: return .warning
        case .paused: return .empty
        case .finished: return .defaultChip
        case .scheduled: return .defaultChip
        }
    }

    /// Where the result of a run is delivered.
    var deliveryLabel: String {
        guard let deliver, !deliver.isEmpty else { return "僅保留在執行紀錄" }
        switch deliver.lowercased() {
        case "local": return "本機"
        case "telegram": return "Telegram"
        case "discord": return "Discord"
        case "slack": return "Slack"
        case "email": return "電子郵件"
        default: return deliver
        }
    }
}

// MARK: - Messaging

/// A chat platform the agent can answer on.
struct AutoPlatform: Identifiable, Hashable {
    var id: String
    var name: String
    var details: String
    var docsURL: String?
    var configured: Bool
    var enabled: Bool
    var gatewayRunning: Bool
    var state: String?
    var errorCode: String?
    var errorMessage: String?
    var homeChannelName: String?
    var homeChannelChatID: String?
    var homeChannelPlatform: String?
    var ingressURL: String?
    var relayFronted: Bool
    var relayExclusive: Bool
    var disabledByRelay: Bool
    var envVars: [AutoEnvVar]
    var updatedAt: Date?

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        let identifier = raw.string("id") ?? ""
        id = identifier.isEmpty ? UUID().uuidString : identifier
        name = raw.string("name") ?? id
        details = raw.string("description") ?? ""
        docsURL = raw.string("docs_url", "docsUrl")
        configured = raw.bool("configured")
        enabled = raw.bool("enabled")
        gatewayRunning = raw.bool("gateway_running", "gatewayRunning")
        state = raw.string("state")
        errorCode = raw.string("error_code", "errorCode")
        errorMessage = raw.string("error_message", "errorMessage")

        let home = raw.record("home_channel", "homeChannel")
        homeChannelName = home?.string("name")
        homeChannelChatID = home?.string("chat_id", "chatId")
        homeChannelPlatform = home?.string("platform")

        ingressURL = raw.string("ingress_url", "ingressUrl")
        relayFronted = raw.bool("relay_fronted", "relayFronted")
        relayExclusive = raw.bool("relay_exclusive", "relayExclusive")
        disabledByRelay = raw.bool("disabled_by_relay", "disabledByRelay")
        envVars = raw.records("env_vars", "envVars").map(AutoEnvVar.init(record:))
        updatedAt = raw.date("updated_at", "updatedAt")
    }

    init(info: MessagingPlatformInfo) {
        id = info.id
        name = info.displayName
        details = info.description ?? ""
        docsURL = info.docsURL
        configured = info.configured ?? false
        enabled = info.enabled ?? false
        gatewayRunning = info.gatewayRunning ?? false
        state = info.state
        errorCode = info.errorCode
        errorMessage = info.errorMessage
        homeChannelName = info.homeChannel?.label
        homeChannelChatID = info.homeChannel?.chatID
        homeChannelPlatform = info.homeChannel?.platform
        ingressURL = info.ingressURL
        relayFronted = info.relayFronted ?? false
        relayExclusive = info.relayExclusive ?? false
        disabledByRelay = info.disabledByRelay ?? false
        envVars = (info.envVars ?? []).map {
            AutoEnvVar(
                key: $0.key ?? "",
                details: $0.description ?? "",
                isSet: $0.isSet ?? false,
                required: $0.required ?? false
            )
        }
        updatedAt = info.updatedAt
    }

    var homeChannelLabel: String {
        guard let homeChannelName, !homeChannelName.isEmpty else { return "尚未設定" }
        return homeChannelName
    }

    var stateLabel: String {
        switch (state ?? "").lowercased() {
        case "connected": return "已連線"
        case "connecting": return "連線中"
        case "disabled": return "已停用"
        case "error", "failed": return "錯誤"
        case "gateway_stopped", "stopped": return "訊息閘道已停止"
        case "needs_setup", "setup_required": return "需要設定"
        case "restart_required": return "需要重新啟動"
        case "retrying": return "重試中"
        case "startup_failed": return "啟動失敗"
        case "": return enabled ? (gatewayRunning ? "已連線" : "閘道未啟動") : "已停用"
        default: return state ?? "未知"
        }
    }

    var stateChipKind: StatusChip.Kind {
        switch (state ?? "").lowercased() {
        case "connected": return .running
        case "connecting", "retrying": return .defaultChip
        case "disabled": return .empty
        case "error", "failed", "startup_failed": return .danger
        case "gateway_stopped", "stopped", "restart_required": return .warning
        case "needs_setup", "setup_required": return .warning
        default:
            if let errorMessage, !errorMessage.isEmpty { return .danger }
            return enabled ? .defaultChip : .empty
        }
    }
}

/// One credential a platform needs.
struct AutoEnvVar: Identifiable, Hashable {
    var key: String
    var details: String
    var isSet: Bool
    var required: Bool

    var id: String { key }

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        key = raw.string("key") ?? ""
        details = raw.string("description") ?? ""
        isSet = raw.bool("is_set", "isSet")
        required = raw.bool("required")
    }

    init(key: String, details: String, isSet: Bool, required: Bool) {
        self.key = key
        self.details = details
        self.isSet = isSet
        self.required = required
    }
}

/// The pairing lists: who may talk to the bot, and who asked to.
struct AutoPairing: Hashable {
    var pending: [AutoPairingUser] = []
    var approved: [AutoPairingUser] = []
}

struct AutoPairingUser: Identifiable, Hashable {
    var platform: String
    var userID: String
    var userName: String?
    var requestID: String?
    var ageMinutes: Int?

    var id: String { requestID ?? userID }

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        platform = raw.string("platform") ?? ""
        userID = raw.string("user_id", "userId") ?? ""
        userName = raw.string("user_name", "userName")
        requestID = raw.string("request_id", "requestId")
        ageMinutes = raw.int("age_minutes", "ageMinutes")
    }

    var displayName: String {
        if let userName, !userName.isEmpty { return userName }
        if let handle = userID.split(separator: "@").first, !handle.isEmpty { return String(handle) }
        return userID
    }
}

/// The relay that fronts a platform with the shared bot.
struct AutoRelayPlatform: Identifiable, Hashable {
    var platform: String
    var botURL: String?
    var accounts: [AutoRelayAccount]

    var id: String { platform }

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        platform = raw.string("platform") ?? ""
        botURL = raw.string("bot_url", "botUrl")
        accounts = raw.records("accounts").map(AutoRelayAccount.init(record:))
    }
}

struct AutoRelayAccount: Identifiable, Hashable {
    var platformUserID: String
    var displayName: String?
    var handle: String?

    var id: String { platformUserID }

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        platformUserID = raw.string("platform_user_id", "platformUserId") ?? ""
        displayName = raw.string("display_name", "displayName")
        handle = raw.string("handle")
    }

    var label: String {
        if let displayName, !displayName.isEmpty { return displayName }
        if let handle, !handle.isEmpty { return handle }
        return platformUserID
    }
}

/// The one-time code that binds a chat account to the relay's bot.
struct AutoRelayCode: Hashable {
    var platform: String
    var code: String
    var command: String
    var botURL: String?
    var expiresAt: Date?

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        platform = raw.string("platform") ?? ""
        code = raw.string("code") ?? ""
        command = raw.string("command") ?? ""
        botURL = raw.string("bot_url", "botUrl")
        expiresAt = raw.date("expires_at", "expiresAt")
    }
}

/// The answer to a connection test.
struct AutoPlatformTest: Hashable {
    var ok: Bool
    var message: String
    var state: String?

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        ok = raw.bool("ok")
        message = raw.string("message") ?? ""
        state = raw.string("state")
    }
}

// MARK: - Webhooks

struct AutoWebhookState: Hashable {
    var enabled: Bool = false
    var baseURL: String = ""
    var subscriptions: [AutoWebhook] = []

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        enabled = raw.bool("enabled")
        baseURL = raw.string("base_url", "baseUrl") ?? ""
        subscriptions = raw.records("subscriptions").map(AutoWebhook.init(record:))
    }
}

struct AutoWebhook: Identifiable, Hashable {
    var name: String
    var details: String
    var events: [String]
    var skills: [String]
    var deliver: String
    var deliverOnly: Bool
    var prompt: String
    var signature: String?
    var url: String?
    var enabled: Bool
    var secretSet: Bool

    var id: String { name }

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        name = raw.string("name") ?? ""
        details = raw.string("description") ?? ""
        events = raw.list("events")
        skills = raw.list("skills")
        deliver = raw.string("deliver") ?? ""
        deliverOnly = raw.bool("deliver_only", "deliverOnly")
        prompt = raw.string("prompt") ?? ""
        signature = raw.string("signature")
        url = raw.string("url")
        enabled = raw.bool("enabled")
        secretSet = raw.bool("secret_set", "secretSet")
    }

    /// The path part of the subscription's URL.
    var path: String {
        guard let url, !url.isEmpty else { return "" }
        if let index = url.firstIndex(of: "?"), let schemeIndex = url.range(of: "://") {
            let host = url[schemeIndex.upperBound..<index]
            let pathPart = url[index...]
            _ = host
            return String(pathPart)
        }
        return url
    }

    var deliverLabel: String {
        switch deliver.lowercased() {
        case "": return "僅寫入日誌"
        case "log": return "僅寫入日誌"
        case "telegram": return "Telegram"
        case "discord": return "Discord"
        case "slack": return "Slack"
        case "email": return "電子郵件"
        case "github": return "GitHub 留言"
        default: return deliver
        }
    }
}

/// The answer to turning the webhook receiver on.
struct AutoWebhookEnableResult: Hashable {
    var ok: Bool
    var enabled: Bool
    var needsRestart: Bool
    var platform: String?
    var restartError: String?

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        ok = raw.bool("ok")
        enabled = raw.bool("enabled")
        needsRestart = raw.bool("needs_restart", "needsRestart")
        platform = raw.string("platform")
        restartError = raw.string("restart_error", "restartError")
    }
}

// MARK: - Memory graph

/// The memory graph the agent has built for this profile.
struct AutoStarmap: Hashable {
    var nodes: [AutoStarmapNode] = []
    var edges: [AutoStarmapEdge] = []
    var clusters: [AutoStarmapCluster] = []
    var cards: [AutoStarmapCard] = []

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        nodes = raw.records("nodes").map(AutoStarmapNode.init(record:))
        edges = raw.records("edges").map(AutoStarmapEdge.init(record:))
        clusters = raw.records("clusters").map(AutoStarmapCluster.init(record:))
        cards = raw.records("memory").map(AutoStarmapCard.init(record:))
    }

    /// Nodes grouped by the category they belong to.
    var groupedNodes: [(category: String, nodes: [AutoStarmapNode])] {
        let buckets = Dictionary(grouping: nodes) { $0.category.isEmpty ? "其他" : $0.category }
        return buckets
            .map { (category: $0.key, nodes: $0.value) }
            .sorted { $0.category < $1.category }
    }
}

struct AutoStarmapNode: Identifiable, Hashable {
    var id: String
    var label: String
    var kind: String
    var category: String
    var useCount: Int
    var state: String
    var memorySource: String?
    var createdBy: String?
    var pinned: Bool
    var timestamp: Date?

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        id = raw.string("id") ?? UUID().uuidString
        label = raw.string("label") ?? id
        kind = raw.string("kind") ?? "memory"
        category = raw.string("category") ?? ""
        useCount = raw.int("use_count", "useCount") ?? 0
        state = raw.string("state") ?? ""
        memorySource = raw.string("memory_source", "memorySource")
        createdBy = raw.string("created_by", "createdBy")
        pinned = raw.bool("pinned")
        timestamp = raw.date("timestamp")
    }

    var kindLabel: String {
        switch kind {
        case "skill": return "技能"
        case "memory": return "記憶"
        default: return kind
        }
    }
}

struct AutoStarmapEdge: Hashable {
    var source: String
    var target: String

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        source = raw.string("source") ?? ""
        target = raw.string("target") ?? ""
    }
}

struct AutoStarmapCluster: Identifiable, Hashable {
    var category: String
    var count: Int

    var id: String { category }

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        category = raw.string("category") ?? ""
        count = raw.int("count") ?? 0
    }
}

/// Freeform memory — a card, not a graph node.
struct AutoStarmapCard: Identifiable, Hashable {
    var source: String
    var title: String
    var body: String
    var timestamp: Date?
    var fingerprint: String?

    var id: String { fingerprint ?? "\(source)-\(title)" }

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        source = raw.string("source") ?? "memory"
        title = raw.string("title") ?? ""
        body = raw.string("body") ?? ""
        timestamp = raw.date("timestamp")
        fingerprint = raw.string("fingerprint")
    }

    var sourceLabel: String {
        source == "profile" ? "代理" : "記憶"
    }
}

/// The full text of one memory node.
struct AutoLearningNode: Hashable {
    var content: String
    var kind: String
    var label: String
    var ok: Bool

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        content = raw.string("content") ?? ""
        kind = raw.string("kind") ?? "memory"
        label = raw.string("label") ?? ""
        ok = raw.bool("ok", fallback: true)
    }

    var kindLabel: String {
        switch kind {
        case "skill": return "技能"
        case "memory": return "記憶"
        default: return kind
        }
    }
}

/// Where a routine can deliver its result.
struct AutoDeliveryTarget: Identifiable, Hashable {
    var id: String
    var name: String
    var homeEnvVar: String?
    var homeTargetSet: Bool

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        id = raw.string("id") ?? UUID().uuidString
        name = raw.string("name") ?? id
        homeEnvVar = raw.string("home_env_var", "homeEnvVar")
        homeTargetSet = raw.bool("home_target_set", "homeTargetSet")
    }
}

// MARK: - Routine writes

/// The answer to asking a running routine to stop.
struct AutoCronCancelResult: Hashable {
    var cancelled: Bool
    var jobID: String
    var executionID: String?
    var detail: String?

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        cancelled = raw.bool("cancelled")
        jobID = raw.string("job_id", "jobId") ?? ""
        executionID = raw.string("execution_id", "executionId")
        detail = raw.string("detail")
    }
}

/// A routine template the gateway serves.
struct AutoBlueprint: Identifiable, Hashable {
    var key: String
    var title: String
    var details: String
    var category: String
    var tags: [String]
    var fields: [AutoBlueprintField]
    var prefill: AutoBlueprintPrefill?

    var id: String { key }

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        key = raw.string("key") ?? ""
        title = raw.string("title") ?? key
        details = raw.string("description") ?? ""
        category = raw.string("category") ?? ""
        tags = raw.list("tags")
        fields = raw.records("fields").map(AutoBlueprintField.init(record:))
        prefill = raw.record("prefill").map(AutoBlueprintPrefill.init(record:))
    }
}

/// One slot a template asks the user to fill.
struct AutoBlueprintField: Identifiable, Hashable, Decodable {
    var name: String
    var kind: String
    var label: String
    var defaultValue: String?
    var options: [String]
    var optional: Bool
    var strict: Bool
    var help: String

    var id: String { name }

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        name = raw.string("name") ?? ""
        kind = raw.string("type") ?? "text"
        label = raw.string("label") ?? name
        defaultValue = raw.string("default")
        options = raw.list("options")
        optional = raw.bool("optional")
        strict = raw.bool("strict", fallback: true)
        help = raw.string("help") ?? ""
    }
}

/// The job a template's defaults would create.
struct AutoBlueprintPrefill: Hashable, Decodable {
    var name: String
    var prompt: String
    var schedule: String
    var deliver: String
    var skills: [String]

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        name = raw.string("name") ?? ""
        prompt = raw.string("prompt") ?? ""
        schedule = raw.string("schedule") ?? ""
        deliver = raw.string("deliver") ?? ""
        skills = raw.list("skills")
    }
}

// MARK: - Messaging extras

/// The platform list plus the catalogue entries this profile could add.
struct AutoMessagingPlatforms: Decodable {
    var platforms: [MessagingPlatformInfo]?
    var available: [AutoCatalogPlatform]?
}

/// A chat platform the gateway knows about but has not installed yet.
struct AutoCatalogPlatform: Identifiable, Hashable {
    var id: String
    var name: String
    var details: String
    var installed: Bool

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        id = raw.string("id", "key") ?? ""
        name = raw.string("name") ?? id
        details = raw.string("description") ?? ""
        installed = raw.bool("installed")
    }
}

/// The answer to saving a platform's configuration.
struct AutoMessagingUpdate: Decodable, Hashable {
    var ok: Bool
    var platform: String
    var hotServed: Bool
    var liveState: String?
    var liveDetail: String?

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        ok = raw.bool("ok")
        platform = raw.string("platform") ?? ""
        hotServed = raw.bool("hot_served", "hotServed")
        let live = raw.record("live")
        liveState = live?.string("state")
        liveDetail = live?.string("detail")
    }
}

/// Where a one-time relay link stands.
struct AutoRelayLinkState: Decodable, Hashable {
    var state: String
    var reason: String?

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        state = raw.string("state") ?? "pending"
        reason = raw.string("reason")
    }

    var stateLabel: String {
        switch state.lowercased() {
        case "pending": return "等待中"
        case "active", "linked": return "已連結"
        case "inactive": return "已失效"
        case "refused": return "已拒絕"
        default: return state
        }
    }
}

// MARK: - Webhook writes

/// The answer to creating a subscription: the route, plus the secret shown once.
struct AutoWebhookCreateResult: Decodable, Hashable {
    var route: AutoWebhook
    var secret: String

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        route = AutoWebhook(record: raw)
        secret = raw.string("secret") ?? ""
    }
}

// MARK: - Inbox

/// One scheduled run whose result is waiting for the user.
///
/// The inbox is read the way the desktop reads it — the sessions a routine
/// produced — so a run that is still going has no result to read and is left
/// out.
struct AutoInboxItem: Identifiable, Hashable {
    var sessionID: String
    var jobID: String
    var jobName: String
    var deliveredAt: Date
    var preview: String
    var unread: Bool
    var running: Bool
    var messageCount: Int

    var id: String { sessionID }

    init(run: SessionInfo, routine: AutoRoutine) {
        sessionID = run.id
        jobID = routine.id
        jobName = routine.name
        deliveredAt = run.endedAt ?? run.lastActive ?? run.startedAt ?? Date()
        preview = (run.preview ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        unread = run.unread == true
        running = run.endedAt == nil
        messageCount = run.messageCount ?? 0
    }
}

// MARK: - Command centre

/// The handle a spawned background action returns.
struct AutoActionHandle: Decodable, Hashable {
    var name: String
    var ok: Bool
    var pid: Int
    var alreadyRunning: Bool

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        name = raw.string("name") ?? ""
        ok = raw.bool("ok", fallback: true)
        pid = raw.int("pid") ?? 0
        alreadyRunning = raw.bool("already_running", "alreadyRunning")
    }
}

/// The tail of a background action.
struct AutoActionStatus: Decodable, Hashable {
    var name: String
    var running: Bool
    var exitCode: Int?
    var pid: Int?
    var lines: [String]

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        name = raw.string("name") ?? ""
        running = raw.bool("running")
        exitCode = raw.int("exit_code", "exitCode")
        pid = raw.int("pid")
        lines = raw.list("lines")
    }
}

/// Token and cost usage over a window.
struct AutoUsage: Decodable, Hashable {
    var periodDays: Int
    var totals: AutoUsageTotals
    var byModel: [AutoUsageModel]
    var daily: [AutoUsageDay]
    var tools: [AutoUsageTool]

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        periodDays = raw.int("period_days", "periodDays") ?? 0
        totals = raw.record("totals").map(AutoUsageTotals.init(record:)) ?? AutoUsageTotals()
        byModel = raw.records("by_model", "byModel").map(AutoUsageModel.init(record:))
        daily = raw.records("daily").map(AutoUsageDay.init(record:))
        tools = raw.records("tools").map(AutoUsageTool.init(record:))
    }
}

struct AutoUsageTotals: Hashable, Decodable {
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    var reasoningTokens: Int = 0
    var cacheReadTokens: Int = 0
    var apiCalls: Int = 0
    var sessions: Int = 0
    var actualCost: Double = 0
    var estimatedCost: Double = 0

    init() {}

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        inputTokens = raw.int("total_input", "totalInput") ?? 0
        outputTokens = raw.int("total_output", "totalOutput") ?? 0
        reasoningTokens = raw.int("total_reasoning", "totalReasoning") ?? 0
        cacheReadTokens = raw.int("total_cache_read", "totalCacheRead") ?? 0
        apiCalls = raw.int("total_api_calls", "totalApiCalls") ?? 0
        sessions = raw.int("total_sessions", "totalSessions") ?? 0
        actualCost = raw.value("total_actual_cost", "totalActualCost")?.number ?? 0
        estimatedCost = raw.value("total_estimated_cost", "totalEstimatedCost")?.number ?? 0
    }

    var totalTokens: Int { inputTokens + outputTokens }
}

struct AutoUsageModel: Identifiable, Hashable, Decodable {
    var model: String
    var provider: String
    var inputTokens: Int
    var outputTokens: Int
    var apiCalls: Int
    var sessions: Int
    var cost: Double

    var id: String { provider.isEmpty ? model : "\(provider)/\(model)" }

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        model = raw.string("model") ?? ""
        provider = raw.string("billing_provider", "billingProvider", "provider") ?? ""
        inputTokens = raw.int("input_tokens", "inputTokens") ?? 0
        outputTokens = raw.int("output_tokens", "outputTokens") ?? 0
        apiCalls = raw.int("api_calls", "apiCalls") ?? 0
        sessions = raw.int("sessions") ?? 0
        cost = raw.value("estimated_cost", "estimatedCost")?.number
            ?? raw.value("actual_cost", "actualCost")?.number
            ?? 0
    }
}

struct AutoUsageDay: Identifiable, Hashable, Decodable {
    var day: String
    var inputTokens: Int
    var outputTokens: Int
    var apiCalls: Int
    var cost: Double

    var id: String { day }

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        day = raw.string("day", "date") ?? ""
        inputTokens = raw.int("input_tokens", "inputTokens") ?? 0
        outputTokens = raw.int("output_tokens", "outputTokens") ?? 0
        apiCalls = raw.int("api_calls", "apiCalls") ?? 0
        cost = raw.value("actual_cost", "actualCost")?.number
            ?? raw.value("estimated_cost", "estimatedCost")?.number
            ?? 0
    }
}

struct AutoUsageTool: Identifiable, Hashable, Decodable {
    var tool: String
    var count: Int
    var percentage: Double

    var id: String { tool }

    init(from decoder: Decoder) throws {
        self.init(record: try AutoRecord(from: decoder))
    }

    init(record raw: AutoRecord) {
        tool = raw.string("tool") ?? ""
        count = raw.int("count") ?? 0
        percentage = raw.value("percentage")?.number ?? 0
    }
}

/// The release the gateway would install.
struct AutoUpdateCheck: Decodable, Hashable {
    var currentVersion: String
    var updateAvailable: Bool
    var canApply: Bool
    var behind: Int?
    var sourceVersion: String?
    var installMethod: String
    var updateCommand: String?
    var message: String?

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        currentVersion = raw.string("current_version", "currentVersion") ?? ""
        updateAvailable = raw.bool("update_available", "updateAvailable")
        canApply = raw.bool("can_apply", "canApply")
        behind = raw.int("behind")
        sourceVersion = raw.string("source_version", "sourceVersion")
        installMethod = raw.string("install_method", "installMethod") ?? ""
        updateCommand = raw.string("update_command", "updateCommand")
        message = raw.string("message")
    }
}

/// The answer to wiping a memory file.
struct AutoMemoryReset: Decodable, Hashable {
    var ok: Bool
    var deleted: [String]

    init(from decoder: Decoder) throws {
        let raw = try AutoRecord(from: decoder)
        ok = raw.bool("ok")
        deleted = raw.list("deleted")
    }
}
