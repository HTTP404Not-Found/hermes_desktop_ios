import Foundation

// MARK: - Event type

/// The gateway's subagent event types.
///
/// Ported from the desktop's `SUBAGENT_EVENT_TYPES`
/// (apps/desktop/src/app/session/hooks/use-message-stream/utils.ts:320-327).
enum HermesSubagentEventType: String, Sendable, Hashable, CaseIterable {
    case spawnRequested = "subagent.spawn_requested"
    case start = "subagent.start"
    case thinking = "subagent.thinking"
    case tool = "subagent.tool"
    case progress = "subagent.progress"
    case complete = "subagent.complete"

    /// The event that ends a run. A completion is terminal by definition, so
    /// an unknown status on it fails closed instead of spinning forever
    /// (desktop `asStatus`, apps/desktop/src/store/subagents.ts:91-112).
    var isTerminalEvent: Bool { self == .complete }
}

// MARK: - Frame

/// One subagent frame as it arrives on the socket.
///
/// The payload is the gateway's own object, read loosely: a frame that
/// carries only some of the fields still renders (desktop
/// `SubagentPayload`, apps/desktop/src/store/subagents.ts:45).
struct HermesSubagentEvent: Sendable, Hashable {
    var type: HermesSubagentEventType
    /// The session the frame belongs to. A frame without one has no roster to
    /// land in and is dropped by the socket.
    var sessionID: String
    var payload: [String: HermesValue]
}

// MARK: - Snapshot

/// The roster the gateway reports for one session.
///
/// The desktop reads it over the `subagent.list` RPC and polls it every
/// five seconds as a safety net under the live events
/// (apps/desktop/src/app/chat/composer/status-stack/use-subagent-snapshot.ts:59-72).
struct HermesSubagentSnapshot: Sendable, Hashable {
    /// The runs the session currently holds.
    var subagents: [[String: HermesValue]]
    /// The delegated tasks that failed and are no longer in the live roster.
    var delegations: [[String: HermesValue]]

    static let empty = HermesSubagentSnapshot(subagents: [], delegations: [])
}

// MARK: - Status

/// The state a subagent run can be in.
///
/// Ported from the desktop's `SubagentStatus`
/// (apps/desktop/src/store/subagents.ts:6).
enum HermesSubagentStatus: String, Sendable, Hashable, Codable {
    case completed
    case failed
    case interrupted
    case queued
    case running

    /// The states that end a run (desktop `TERMINAL`,
    /// apps/desktop/src/store/subagents.ts:43).
    var isTerminal: Bool {
        self == .completed || self == .failed || self == .interrupted
    }

    /// The states the header counts and the body shows (desktop
    /// `activeSubagentCount`, apps/desktop/src/store/subagents.ts:428).
    var isActive: Bool {
        self == .queued || self == .running
    }

    /// The raw statuses that end a run, before normalization (desktop
    /// `SUBAGENT_TERMINAL_STATUSES`, apps/desktop/src/store/subagents.ts:400-408).
    static let terminalRawStatuses: Set<String> = [
        "completed", "failed", "interrupted", "timeout", "error", "cancelled", "canceled",
    ]

    /// Normalize a gateway status into one of the five states.
    ///
    /// Ported from the desktop's `asStatus`
    /// (apps/desktop/src/store/subagents.ts:91-112): `timeout`/`error` fail,
    /// `cancelled`/`canceled` interrupt, and an unrecognized status is
    /// lenient while the run is live — but a completion carries a status the
    /// store does not know, it fails closed rather than leave a dead row
    /// spinning as `running` forever.
    static func normalize(_ raw: String?, terminalEvent: Bool) -> HermesSubagentStatus {
        switch raw {
        case "completed": return .completed
        case "failed": return .failed
        case "interrupted": return .interrupted
        case "timeout", "error": return .failed
        case "cancelled", "canceled": return .interrupted
        default: break
        }

        if terminalEvent {
            return .failed
        }

        return raw == "queued" ? .queued : .running
    }

    /// True only for a completion carrying a status that ends the run — the
    /// one frame an interrupted session still has to let through
    /// (desktop `isTerminalSubagentCompletion`,
    /// apps/desktop/src/store/subagents.ts:412-420).
    static func isTerminalCompletion(type: HermesSubagentEventType, payload: [String: HermesValue]) -> Bool {
        guard type.isTerminalEvent else { return false }
        guard let raw = payload["status"], case .string(let value) = raw else { return false }
        return terminalRawStatuses.contains(value)
    }
}

// MARK: - Stream

/// What a line of a subagent's own activity is.
///
/// Ported from the desktop's `SubagentStreamKind`
/// (apps/desktop/src/store/subagents.ts:7).
enum HermesSubagentStreamKind: String, Sendable, Hashable {
    case progress
    case summary
    case thinking
    case tool
}

/// One line of a subagent's own activity.
///
/// Ported from the desktop's `SubagentStreamEntry`
/// (apps/desktop/src/store/subagents.ts:9-14).
struct HermesSubagentStreamEntry: Identifiable, Sendable, Hashable {
    var id: UUID = UUID()
    /// When the line arrived.
    var at: Date
    /// Whether the line reports a failure.
    var isError: Bool
    var kind: HermesSubagentStreamKind
    var text: String

    init(at: Date, isError: Bool = false, kind: HermesSubagentStreamKind, text: String) {
        self.at = at
        self.isError = isError
        self.kind = kind
        self.text = text
    }
}

// MARK: - Model

/// One subagent run as the composer shows it.
///
/// Ported from the desktop's `SubagentProgress`
/// (apps/desktop/src/store/subagents.ts:16-43).
struct HermesSubagent: Identifiable, Sendable, Hashable {

    /// The stream keeps at most this many lines (desktop `MAX_STREAM`,
    /// apps/desktop/src/store/subagents.ts:44).
    static let maxStreamEntries = 24
    /// How long a line may grow before it is cut (desktop `PREVIEW_MAX`,
    /// apps/desktop/src/store/subagents.ts:45).
    static let previewMax = 220
    /// How long a tool preview may grow (desktop `TOOL_PREVIEW_MAX`,
    /// apps/desktop/src/store/subagents.ts:46).
    static let toolPreviewMax = 96

    var id: String
    /// The run this one was spawned from, when it is a child.
    var parentID: String?
    /// The task the run was given.
    var goal: String
    /// The child's own session id — lets a UI open its session.
    var sessionID: String?
    /// The batch id, so concurrent fan-outs never merge into one group.
    var delegationID: String?
    var model: String?
    var status: HermesSubagentStatus
    /// How many tasks the batch holds.
    var taskCount: Int
    /// Which task of the batch this is.
    var taskIndex: Int
    var startedAt: Date
    var updatedAt: Date
    var durationSeconds: Double?
    var costUSD: Double?
    var inputTokens: Int?
    var outputTokens: Int?
    var toolCount: Int?
    var filesRead: [String]
    var filesWritten: [String]
    /// The run's own activity, newest last.
    var stream: [HermesSubagentStreamEntry]
    var summary: String?
    /// The tool running right now — cleared once the status is terminal.
    var currentTool: String?

    /// The newest line of activity, the one the row shows under the goal.
    var latestActivityText: String? { stream.last?.text }

    /// The newest tool line, when the run has one.
    var latestToolText: String? {
        stream.last { $0.kind == .tool }?.text
    }

    /// The elapsed seconds since the run started.
    func elapsedSeconds(at date: Date) -> Int {
        max(0, Int(date.timeIntervalSince(startedAt)))
    }

    // MARK: Building

    /// Build a run from an event payload.
    ///
    /// Ported from the desktop's `toProgress`
    /// (apps/desktop/src/store/subagents.ts:211-243). The parse is loose by
    /// design: a field that is missing falls back to the previous run's value
    /// and never discards the frame.
    init(
        payload: [String: HermesValue],
        previous: HermesSubagent? = nil,
        eventType: HermesSubagentEventType? = nil,
        now: Date = Date()
    ) {
        let status = HermesSubagentStatus.normalize(
            Self.rawStatus(payload),
            terminalEvent: eventType?.isTerminalEvent ?? false
        )
        let tool = Self.string(payload["tool_name"])

        var stream = previous?.stream ?? []
        for entry in Self.streamEntries(
            payload: payload,
            status: status,
            eventType: eventType,
            at: now
        ) {
            stream = Self.appending(entry, to: stream)
        }

        let filesRead = Self.stringList(payload["files_read"])
        let filesWritten = Self.stringList(payload["files_written"])
        let parent = Self.string(payload["parent_id"])
        let goal = Self.string(payload["goal"])
        let childSession = Self.string(payload["child_session_id"])
        let delegation = Self.string(payload["delegation_id"])
        let model = Self.string(payload["model"])
        let summary = Self.string(payload["summary"])
        let timeout = Self.timeoutSummary(payload: payload)

        self.id = previous?.id ?? Self.identifier(for: payload)
        self.parentID = parent.isEmpty ? previous?.parentID : parent
        self.goal = goal.isEmpty ? (previous?.goal ?? "Subagent") : goal
        self.sessionID = childSession.isEmpty ? previous?.sessionID : childSession
        self.delegationID = delegation.isEmpty ? previous?.delegationID : delegation
        self.model = model.isEmpty ? previous?.model : model
        self.status = status
        self.taskCount = Self.integer(payload["task_count"]) ?? previous?.taskCount ?? 1
        self.taskIndex = Self.integer(payload["task_index"]) ?? previous?.taskIndex ?? 0
        self.startedAt = previous?.startedAt ?? now
        self.updatedAt = now
        self.durationSeconds = Self.number(payload["duration_seconds"]) ?? previous?.durationSeconds
        self.costUSD = Self.number(payload["cost_usd"]) ?? previous?.costUSD
        self.inputTokens = Self.integer(payload["input_tokens"]) ?? previous?.inputTokens
        self.outputTokens = Self.integer(payload["output_tokens"]) ?? previous?.outputTokens
        self.toolCount = Self.integer(payload["tool_count"]) ?? previous?.toolCount
        self.filesRead = filesRead.isEmpty ? (previous?.filesRead ?? []) : filesRead
        self.filesWritten = filesWritten.isEmpty ? (previous?.filesWritten ?? []) : filesWritten
        self.stream = stream
        self.summary = summary.isEmpty ? (timeout.isEmpty ? previous?.summary : timeout) : summary
        self.currentTool = status.isTerminal ? nil : (tool.isEmpty ? previous?.currentTool : tool)
    }

    // MARK: Payload reading

    /// The gateway's raw status string.
    static func rawStatus(_ payload: [String: HermesValue]) -> String? {
        guard let value = payload["status"], case .string(let raw) = value else { return nil }
        return raw
    }

    /// A string field, or the empty string (desktop `str`,
    /// apps/desktop/src/store/subagents.ts:86).
    static func string(_ value: HermesValue?) -> String {
        if case .string(let text) = value { return text }
        return ""
    }

    /// A finite number field, or nothing (desktop `num`,
    /// apps/desktop/src/store/subagents.ts:87).
    static func number(_ value: HermesValue?) -> Double? {
        if case .number(let number) = value, number.isFinite { return number }
        return nil
    }

    /// A whole number field, or nothing.
    static func integer(_ value: HermesValue?) -> Int? {
        guard let number = number(value) else { return nil }
        return Int(number)
    }

    /// A boolean field, or false.
    static func bool(_ value: HermesValue?) -> Bool {
        if case .bool(let flag) = value { return flag }
        return false
    }

    /// An object field, or nothing.
    static func object(_ value: HermesValue?) -> [String: HermesValue]? {
        if case .object(let fields) = value { return fields }
        return nil
    }

    /// A list of strings, dropping anything that is not one (desktop
    /// `strList`, apps/desktop/src/store/subagents.ts:88).
    static func stringList(_ value: HermesValue?) -> [String] {
        guard case .array(let items) = value else { return [] }
        return items.compactMap { item in
            if case .string(let text) = item { return text }
            return nil
        }
    }

    /// The id a payload names. Without one, a stable identity is composed
    /// from the parent, the task index and the goal (desktop `idOf`,
    /// apps/desktop/src/store/subagents.ts:149-150).
    static func identifier(for payload: [String: HermesValue]) -> String {
        let explicit = string(payload["subagent_id"])
        if !explicit.isEmpty { return explicit }

        let parent = string(payload["parent_id"])
        let index = integer(payload["task_index"]) ?? 0
        return "\(parent.isEmpty ? "root" : parent):\(index):\(string(payload["goal"]))"
    }

    // MARK: Formatting

    /// One line, at most `max` characters (desktop `compact`,
    /// apps/desktop/src/store/subagents.ts:114-125).
    static func compact(_ text: String, max: Int = previewMax) -> String {
        let line = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !line.isEmpty else { return "" }

        let limit = Swift.max(1, max)
        return line.count > limit ? String(line.prefix(limit - 1)) + "…" : line
    }

    /// `execute_code` becomes `Execute Code` (desktop `toolLabel`,
    /// apps/desktop/src/store/subagents.ts:127).
    static func toolLabel(_ name: String) -> String {
        let label = name
            .split(separator: "_")
            .filter { !$0.isEmpty }
            .map { capitalize(String($0)) }
            .joined(separator: " ")
        return label.isEmpty ? name : label
    }

    /// `Execute Code("preview")` (desktop `formatTool`,
    /// apps/desktop/src/store/subagents.ts:129-134).
    static func formatTool(_ name: String, preview: String = "") -> String {
        let snippet = compact(preview, max: toolPreviewMax)
        return snippet.isEmpty ? toolLabel(name) : "\(toolLabel(name))(\"\(snippet)\")"
    }

    /// The reason a hard child timeout ended the run (desktop
    /// `timeoutSummary`, apps/desktop/src/store/subagents.ts:165-169).
    static func timeoutSummary(payload: [String: HermesValue]) -> String {
        guard rawStatus(payload) == "timeout" else { return "" }
        guard let seconds = number(payload["duration_seconds"]) else { return "Timed out after ?s" }
        return "Timed out after \(formatSeconds(seconds))s"
    }

    /// A number the way the desktop prints it: no trailing `.0`.
    static func formatSeconds(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(value)
    }

    /// Uppercase the first character, leave the rest (desktop `capitalize`,
    /// apps/desktop/src/lib/text.ts:15).
    static func capitalize(_ text: String) -> String {
        guard let first = text.first else { return text }
        return String(first).uppercased() + text.dropFirst()
    }

    /// Elapsed time as the desktop prints it: `45s`, then `63:20`
    /// (desktop `formatElapsed`,
    /// apps/desktop/src/components/chat/activity-timer.ts:24-30).
    static func formatElapsed(_ seconds: Int) -> String {
        let value = max(0, seconds)
        if value < 60 { return "\(value)s" }
        return "\(value / 60):\(String(format: "%02d", value % 60))"
    }

    // MARK: Stream building

    /// The lines one frame contributes (desktop `streamFromPayload`,
    /// apps/desktop/src/store/subagents.ts:171-209).
    static func streamEntries(
        payload: [String: HermesValue],
        status: HermesSubagentStatus,
        eventType: HermesSubagentEventType?,
        at: Date
    ) -> [HermesSubagentStreamEntry] {
        var out: [HermesSubagentStreamEntry] = []
        let tool = string(payload["tool_name"])
        let preview = string(payload["tool_preview"]).isEmpty
            ? string(payload["text"])
            : string(payload["tool_preview"])
        let text = compact(string(payload["text"]).isEmpty ? preview : string(payload["text"]))
        let isError = bool(payload["error"])

        for tail in outputTail(payload["output_tail"]) {
            let line: String
            let kind: HermesSubagentStreamKind
            if let tailTool = tail.tool, !tailTool.isEmpty {
                line = formatTool(tailTool, preview: tail.preview ?? "")
                kind = .tool
            } else {
                line = compact(tail.preview ?? "")
                kind = .progress
            }
            if !line.isEmpty {
                out.append(HermesSubagentStreamEntry(at: at, isError: tail.isError, kind: kind, text: line))
            }
        }

        if !tool.isEmpty {
            out.append(HermesSubagentStreamEntry(at: at, isError: isError, kind: .tool, text: formatTool(tool, preview: preview)))
        }

        if eventType == .progress && !text.isEmpty {
            out.append(HermesSubagentStreamEntry(at: at, isError: isError, kind: .progress, text: text))
        }

        if eventType == .thinking && !text.isEmpty {
            out.append(HermesSubagentStreamEntry(at: at, kind: .thinking, text: text))
        }

        let summary = compact(summaryText(payload))
        if status.isTerminal && !summary.isEmpty {
            out.append(HermesSubagentStreamEntry(at: at, isError: status == .failed, kind: .summary, text: summary))
        }

        return out
    }

    /// The one-line reason a terminal run ended (desktop's summary chain,
    /// apps/desktop/src/store/subagents.ts:202).
    static func summaryText(_ payload: [String: HermesValue]) -> String {
        let summary = string(payload["summary"])
        if !summary.isEmpty { return summary }
        let text = string(payload["text"])
        if !text.isEmpty { return text }
        return timeoutSummary(payload: payload)
    }

    /// The tail of the run's output the gateway sent with the frame (desktop
    /// `asTail`, apps/desktop/src/store/subagents.ts:138-147).
    static func outputTail(_ value: HermesValue?) -> [(isError: Bool, preview: String?, tool: String?)] {
        guard case .array(let items) = value else { return [] }
        return items.compactMap { item in
            guard case .object(let fields) = item else { return nil }
            let preview = string(fields["preview"])
            let tool = string(fields["tool"])
            return (
                isError: bool(fields["is_error"]),
                preview: preview.isEmpty ? nil : preview,
                tool: tool.isEmpty ? nil : tool
            )
        }
    }

    /// Append one line, dropping a repeat of the line before it and keeping
    /// the newest `maxStreamEntries` (desktop `appendStream`,
    /// apps/desktop/src/store/subagents.ts:153-161).
    static func appending(
        _ entry: HermesSubagentStreamEntry,
        to stream: [HermesSubagentStreamEntry]
    ) -> [HermesSubagentStreamEntry] {
        if let last = stream.last,
           last.kind == entry.kind,
           last.text == entry.text,
           last.isError == entry.isError
        {
            return stream
        }

        var next = stream
        next.append(entry)
        if next.count > maxStreamEntries {
            next.removeFirst(next.count - maxStreamEntries)
        }
        return next
    }
}

// MARK: - Tree

/// A run and the runs it spawned (desktop `SubagentNode`,
/// apps/desktop/src/store/subagents.ts:45).
struct HermesSubagentNode: Identifiable, Sendable, Hashable {
    var run: HermesSubagent
    var children: [HermesSubagentNode]

    var id: String { run.id }
}

/// Group runs by the parent they were spawned from (desktop
/// `buildSubagentTree`, apps/desktop/src/store/subagents.ts:424-449).
enum HermesSubagentTree {
    static func build(_ items: [HermesSubagent]) -> [HermesSubagentNode] {
        var runs: [String: HermesSubagent] = [:]
        for item in items {
            runs[item.id] = item
        }

        // A run whose parent is not in the list is a root, the way the
        // desktop treats a parent it cannot find.
        var childIDs: [String: [String]] = [:]
        var rootIDs: [String] = []
        for item in items {
            if let parentID = item.parentID, runs[parentID] != nil {
                childIDs[parentID, default: []].append(item.id)
            } else {
                rootIDs.append(item.id)
            }
        }

        func sort(_ a: HermesSubagentNode, _ b: HermesSubagentNode) -> Bool {
            if a.run.startedAt != b.run.startedAt { return a.run.startedAt < b.run.startedAt }
            if a.run.taskIndex != b.run.taskIndex { return a.run.taskIndex < b.run.taskIndex }
            return a.run.goal < b.run.goal
        }

        func node(_ id: String) -> HermesSubagentNode {
            let run = runs[id] ?? HermesSubagent(payload: [:])
            return HermesSubagentNode(run: run, children: (childIDs[id] ?? []).map(node))
        }

        func walk(_ node: HermesSubagentNode) -> HermesSubagentNode {
            var node = node
            node.children.sort(by: sort)
            node.children = node.children.map(walk)
            return node
        }

        return rootIDs.map(node).sorted(by: sort).map(walk)
    }
}

// MARK: - Roster

/// The runs of one session, and the rules that keep them honest.
///
/// Ported from the desktop's `$subagentsBySession` store and its helpers
/// (apps/desktop/src/store/subagents.ts:47-63, 246-320, 341-396).
struct HermesSubagentRoster: Sendable, Hashable {

    /// Every row the session knows about.
    private(set) var items: [HermesSubagent] = []
    /// The ids of runs that already ended. A late frame cannot revive them:
    /// a turn prunes display rows, not child identities.
    private(set) var retired: Set<String> = []

    /// The runs that are still going — the ones the header counts and the
    /// body shows (desktop `activeSubagentCount`,
    /// apps/desktop/src/store/subagents.ts:428-429).
    var live: [HermesSubagent] {
        items.filter { $0.status.isActive }
    }

    /// How many runs are still going.
    var activeCount: Int { live.count }

    /// How many runs ended badly.
    var failedCount: Int {
        items.filter { $0.status == .failed || $0.status == .interrupted }.count
    }

    // MARK: Writing

    /// Apply one frame (desktop `upsertSubagent`,
    /// apps/desktop/src/store/subagents.ts:378-396).
    ///
    /// A retired id is ignored, a row that already ended is never updated,
    /// and a frame for a row that does not exist is only accepted when
    /// `createIfMissing` says so.
    @discardableResult
    mutating func upsert(
        payload: [String: HermesValue],
        eventType: HermesSubagentEventType? = nil,
        createIfMissing: Bool = true,
        now: Date = Date()
    ) -> Bool {
        let id = HermesSubagent.identifier(for: payload)
        if retired.contains(id) { return false }

        let index = items.firstIndex { $0.id == id }
        if index == nil && !createIfMissing { return false }

        let previous = index.map { items[$0] }
        if let previous, previous.status.isTerminal { return false }

        let next = HermesSubagent(payload: payload, previous: previous, eventType: eventType, now: now)
        var nextItems = items
        if let index {
            nextItems[index] = next
        } else {
            nextItems.append(next)
        }
        setItems(nextItems)
        return true
    }

    /// Apply one socket frame.
    ///
    /// A spawn or a start creates the row; every other frame only updates a
    /// row that already exists (desktop
    /// apps/desktop/src/app/session/hooks/use-message-stream/gateway-event/tools.ts:257-261).
    @discardableResult
    mutating func apply(_ event: HermesSubagentEvent, now: Date = Date()) -> Bool {
        let creates = event.type == .spawnRequested || event.type == .start
        return upsert(
            payload: event.payload,
            eventType: event.type,
            createIfMissing: creates,
            now: now
        )
    }

    /// Merge a snapshot read from the gateway (desktop
    /// `reconcileSubagentSnapshot`,
    /// apps/desktop/src/store/subagents.ts:246-320).
    ///
    /// The snapshot never replaces the stream history: a live row keeps what
    /// it has already shown, and a row that already ended keeps its ending.
    @discardableResult
    mutating func reconcile(
        children: [[String: HermesValue]],
        failedDelegations: [[String: HermesValue]] = [],
        now: Date = Date()
    ) -> Bool {
        let previous = items
        let ids = Set(
            children
                .map { HermesSubagent.string($0["subagent_id"]) }
                .filter { !$0.isEmpty }
        )
        var next = previous.filter { $0.status.isTerminal || ids.contains($0.id) }

        for payload in children {
            let id = HermesSubagent.string(payload["subagent_id"])
            if id.isEmpty || retired.contains(id) { continue }

            let index = next.firstIndex { $0.id == id }
            let prev = index.map { next[$0] }
            if let prev, prev.status.isTerminal { continue }

            var projected = HermesSubagent(payload: payload, previous: prev, eventType: nil, now: now)
            if let started = HermesSubagent.number(payload["started_at"]), started != 0 {
                projected.startedAt = Date(timeIntervalSince1970: started)
            } else if let prev {
                projected.startedAt = prev.startedAt
            }
            projected.updatedAt = prev?.updatedAt ?? projected.startedAt

            // A roster records the last tool, not a call that is running now.
            // Seed cold activity only; a repeated snapshot must not append
            // over newer live text.
            if projected.stream.isEmpty {
                let lastTool = HermesSubagent.string(payload["last_tool"])
                if !lastTool.isEmpty {
                    projected.stream = [
                        HermesSubagentStreamEntry(
                            at: projected.updatedAt,
                            kind: .tool,
                            text: HermesSubagent.formatTool(lastTool)
                        )
                    ]
                }
            }

            if let index {
                next[index] = projected
            } else {
                next.append(projected)
            }
        }

        for payload in failedDelegations {
            let delegationID = HermesSubagent.string(payload["delegation_id"])
            let taskIndex = HermesSubagent.integer(payload["task_index"]) ?? 0
            let id = "delegation:\(delegationID):\(taskIndex)"

            if delegationID.isEmpty || retired.contains(id) { continue }
            if next.contains(where: {
                $0.id == id || ($0.delegationID == delegationID && $0.taskIndex == taskIndex)
            }) { continue }

            let completed = HermesSubagent.number(payload["completed_at"])
            let at = completed.map { Date(timeIntervalSince1970: $0) } ?? now
            let dispatched = HermesSubagent.number(payload["dispatched_at"])
            let startedAt = dispatched.map { Date(timeIntervalSince1970: $0) } ?? at

            var failed = payload
            failed["subagent_id"] = .string(id)
            failed["summary"] = .string(HermesSubagent.string(payload["error"]))

            var projected = HermesSubagent(payload: failed, previous: nil, eventType: .complete, now: at)
            projected.id = id
            projected.startedAt = startedAt
            projected.updatedAt = at
            projected.durationSeconds = max(0, (at.timeIntervalSince(startedAt)).rounded())
            next.append(projected)
        }

        if next != previous {
            setItems(next)
            return true
        }
        return false
    }

    /// Drop the rows that ended, keeping the ones that are still going
    /// (desktop `pruneFinishedSessionSubagents`,
    /// apps/desktop/src/store/subagents.ts:341-357).
    mutating func pruneFinished() {
        let next = items.filter { $0.status.isActive }
        if next.count == items.count { return }
        setItems(next)
    }

    /// Drop the placeholder rows the delegate tool makes, once the real
    /// native event arrives (desktop `pruneDelegateFallbackSubagents`,
    /// apps/desktop/src/store/subagents.ts:360-376).
    mutating func removeDelegateFallbacks() {
        let next = items.filter { !$0.id.hasPrefix("delegate-tool:") }
        if next.count == items.count { return }
        setItems(next)
    }

    /// Forget the session — its rows and the retired ids with them (desktop
    /// `clearSessionSubagents`, apps/desktop/src/store/subagents.ts:322-333).
    mutating func clear() {
        items = []
        retired = []
    }

    /// Replace the rows and retire the ones that ended (desktop
    /// `setSessionSubagents`, apps/desktop/src/store/subagents.ts:50-63).
    private mutating func setItems(_ next: [HermesSubagent]) {
        for item in items where item.status.isTerminal {
            retired.insert(item.id)
        }
        items = next
    }
}
