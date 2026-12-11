import SwiftUI

// MARK: - Section label

/// The group label above a settings section, in the Portal's style.
struct SettingsSectionLabel: View {
    var title: String
    var subtitle: String?

    var body: some View {
        if let subtitle {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).sectionLabel()
                Text(subtitle)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            Text(title).sectionLabel()
        }
    }
}

// MARK: - Field kinds

/// How one config field is edited.
///
/// The live schema decides; this table is what a gateway too old to publish
/// one falls back to, so the screens still offer the settings that backend
/// understands.
enum SettingsFieldKind: Equatable {
    case toggle
    case number
    case text
    case choice([String])
    case unsupported

    static func == (lhs: SettingsFieldKind, rhs: SettingsFieldKind) -> Bool {
        switch (lhs, rhs) {
        case (.toggle, .toggle), (.number, .number), (.text, .text), (.unsupported, .unsupported):
            return true
        case (.choice(let l), .choice(let r)): return l == r
        default: return false
        }
    }
}

/// The fields the settings screens edit, for a gateway without a schema.
enum SettingsFieldFallback {
    static let reasoningEfforts = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"]

    static let kinds: [String: SettingsFieldKind] = [
        // Model
        "model_context_length": .number,
        "agent.reasoning_effort": .choice(reasoningEfforts),
        "agent.service_tier": .choice(["", "normal", "fast", "auto", "cold"]),
        // Voice — the desktop's schema-side override (app/settings/constants.ts:256):
        // "chained" is speech → text → Hermes → text → speech, "gpt-live" hands
        // the microphone to a full-duplex voice model. The old list named modes
        // this backend never had.
        "voice.voice_chat_mode": .choice(["chained", "gpt-live"]),
        "voice.max_recording_seconds": .number,
        "voice.client_direct": .toggle,
        "voice.auto_tts": .toggle,
        "stt.enabled": .toggle,
        "stt.provider": .choice(["local", "groq", "openai", "mistral", "xai", "elevenlabs", "deepinfra"]),
        "stt.streaming": .toggle,
        "stt.echo_transcripts": .toggle,
        "tts.provider": .choice(["edge", "elevenlabs", "openai", "xai", "minimax", "mistral", "gemini", "neutts", "kittentts", "piper"]),
        // Chat
        "timezone": .text,
        "agent.image_input_mode": .choice(["auto", "native", "text"]),
        // Workspace
        "terminal.cwd": .text,
        "desktop.repo_scan_enabled": .toggle,
        "terminal.persistent_shell": .toggle,
        "terminal.env_passthrough": .toggle,
        "code_execution.mode": .choice(["project", "strict"]),
        "file_read_max_chars": .number,
        // Browser
        "browser.use_real_profile": .toggle,
        "browser.allow_private_urls": .toggle,
        "browser.auto_local_for_private_urls": .toggle,
        // Sessions — the gateway's own retention defaults
        // (hermes_cli/config_defaults.py:2226-2230). The gateway's config
        // schema publishes neither key, so the fallback table is the only way
        // the phone can offer them.
        "sessions.auto_archive": .toggle,
        "sessions.auto_archive_days": .number,
        // Safety
        "approvals.mode": .choice(["manual", "smart", "off"]),
        "approvals.timeout": .number,
        "approvals.mcp_reload_confirm": .toggle,
        "security.redact_secrets": .toggle,
        "security.allow_private_urls": .toggle,
        "checkpoints.enabled": .toggle,
        // Memory
        "memory.memory_enabled": .toggle,
        "memory.user_profile_enabled": .toggle,
        "memory.memory_char_limit": .number,
        "memory.user_char_limit": .number,
        // Context engine — the desktop's schema-side override
        // (app/settings/constants.ts:238) lists "compressor", the built-in lossy
        // summarizer, which the gateway's own schema leaves out
        // (hermes_cli/web_server_config.py:146 offers "default"/"custom" only)
        // even though it is the shipped default
        // (hermes_cli/config_defaults.py:1248).
        "context.engine": .choice(["compressor", "default", "custom"]),
        "compression.enabled": .toggle,
        "compression.threshold": .number,
        "compression.target_ratio": .number,
        "compression.protect_last_n": .number,
        // Advanced
        "agent.max_turns": .number,
        "agent.api_max_retries": .number,
        "agent.tool_use_enforcement": .choice(["auto", "true", "false"]),
        "terminal.backend": .choice(["local", "docker", "ssh", "modal", "daytona", "vercel_sandbox"]),
        "terminal.timeout": .number,
        "tool_output.max_bytes": .number,
        "tool_output.max_lines": .number,
        "tool_output.max_line_length": .number,
        "checkpoints.max_snapshots": .number,
        // Delegation
        "delegation.max_iterations": .number,
        "delegation.max_concurrent_children": .number,
        "delegation.child_timeout_seconds": .number,
        "delegation.reasoning_effort": .choice(reasoningEfforts),
    ]
}

// MARK: - Config field

/// One config field, edited the way the gateway's schema describes it.
///
/// A `select` offers exactly the options the gateway declared, so a picker
/// never offers a mode this backend does not know.
struct SettingsConfigField: View {
    let store: SettingsStore
    let path: String
    var title: String
    var subtitle: String?
    var placeholder: String?
    /// The label of the option that writes an empty value.
    var emptyOption: String?
    /// Overrides the schema's own options.
    var options: [String]?

    @State private var draft: String = ""
    @FocusState private var isFocused: Bool

    private var field: SettingsConfigSchema.Field? { store.schema?.field(path) }

    private var kind: SettingsFieldKind {
        if let options { return .choice(options) }
        guard let field else { return SettingsFieldFallback.kinds[path] ?? .unsupported }
        switch field.type {
        case "boolean": return .toggle
        case "number": return .number
        case "select":
            let labels = field.optionLabels.filter { !$0.isEmpty }
            return labels.isEmpty ? .unsupported : .choice(labels)
        case "string": return .text
        default: return .unsupported
        }
    }

    private var currentValue: String {
        store.string(at: path) ?? ""
    }

    var body: some View {
        switch kind {
        case .toggle:
            toggleRow
        case .number:
            numberRow
        case .choice:
            choiceRow
        case .text:
            textRow
        case .unsupported:
            unsupportedRow
        }
    }

    // MARK: Rows

    private var toggleRow: some View {
        Toggle(isOn: Binding(
            get: { store.bool(at: path) ?? false },
            set: { newValue in Task { await store.set(path, to: .bool(newValue)) } }
        )) {
            label
        }
    }

    private var numberRow: some View {
        HStack(spacing: 10) {
            label
            Spacer(minLength: 8)
            TextField(placeholder ?? "數值", text: $draft)
                .font(Typo.field)
                .multilineTextAlignment(.trailing)
                .keyboardType(.decimalPad)
                .frame(maxWidth: 130)
                .focused($isFocused)
                .onChange(of: isFocused) { _, focused in
                    if !focused { commitNumber() }
                }
            if isNumberDirty {
                Button("儲存") { commitNumber() }
                    .font(Typo.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(Primitive.blue)
            }
        }
        .onAppear { draft = currentValue }
    }

    private var textRow: some View {
        HStack(spacing: 10) {
            label
            Spacer(minLength: 8)
            TextField(placeholder ?? "值", text: $draft)
                .font(Typo.field)
                .multilineTextAlignment(.trailing)
                .focused($isFocused)
                .onChange(of: isFocused) { _, focused in
                    if !focused { commitText() }
                }
            if draft != currentValue {
                Button("儲存") { commitText() }
                    .font(Typo.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(Primitive.blue)
            }
        }
        .onAppear { draft = currentValue }
    }

    private var choiceRow: some View {
        Picker(title, selection: Binding(
            get: { currentValue },
            set: { newValue in Task { await store.set(path, to: .string(newValue)) } }
        )) {
            if let emptyOption {
                Text(emptyOption).tag("")
            }
            ForEach(choiceOptions, id: \.self) { option in
                Text(option).tag(option)
            }
        }
        .pickerStyle(.menu)
    }

    private var unsupportedRow: some View {
        HStack(spacing: 10) {
            label
            Spacer(minLength: 8)
            Text("此後端版本不支援")
                .font(Typo.meta)
                .foregroundStyle(Palette.textTertiary)
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(Typo.body)
                .foregroundStyle(Palette.textPrimary)
            if let subtitle {
                Text(subtitle)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
    }

    // MARK: Values

    /// The options on screen. A value the gateway holds that the schema does
    /// not list stays listed, so the picker shows what is actually set.
    private var choiceOptions: [String] {
        guard case .choice(let declared) = kind else { return [] }
        var options = declared
        if !currentValue.isEmpty, !options.contains(currentValue) {
            options.insert(currentValue, at: 0)
        }
        return options
    }

    private var isNumberDirty: Bool {
        guard let parsed = Double(draft) else { return false }
        return abs(parsed - (store.number(at: path) ?? 0)) > 0.0001
    }

    private func commitNumber() {
        guard let parsed = Double(draft.trimmingCharacters(in: .whitespaces)) else { return }
        Task { await store.set(path, to: .number(parsed)) }
    }

    private func commitText() {
        let trimmed = draft.trimmingCharacters(in: .whitespaces)
        guard trimmed != currentValue else { return }
        Task { await store.set(path, to: .string(trimmed)) }
    }
}

// MARK: - Config list field

/// One config field that holds a list of strings — the folders to scan, the
/// paths to skip, the commands to allow.
struct SettingsConfigListField: View {
    let store: SettingsStore
    let path: String
    var title: String
    var subtitle: String?
    var placeholder: String

    @State private var draft: String = ""

    private var items: [String] {
        (store.list(at: path) ?? []).compactMap(\.string)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            }

            ForEach(items, id: \.self) { item in
                HStack(spacing: 8) {
                    Text(item)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Button {
                        remove(item)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Palette.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("移除 " + item)
                }
            }

            HStack(spacing: 8) {
                TextField(placeholder, text: $draft)
                    .font(Typo.field)
                    .onSubmit { add() }
                Button("新增") { add() }
                    .font(Typo.caption)
                    .buttonStyle(.plain)
                    .foregroundStyle(Primitive.blue)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func add() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !items.contains(value) else { return }
        draft = ""
        Task { await store.set(path, to: .array((items + [value]).map { HermesValue.string($0) })) }
    }

    private func remove(_ item: String) {
        let kept = items.filter { $0 != item }
        Task { await store.set(path, to: .array(kept.map { HermesValue.string($0) })) }
    }
}

// MARK: - Rows

/// A settings row that shows a value on the trailing side.
struct SettingsValueRow: View {
    var title: String
    var value: String
    var systemImage: String?
    var tint: Color = Primitive.blue

    var body: some View {
        HStack(spacing: 12) {
            if let systemImage {
                IconTile(systemImage: systemImage, colors: [tint, tint.opacity(0.6)], size: 30)
            }
            Text(title)
                .font(Typo.body)
                .foregroundStyle(Palette.textPrimary)
            Spacer(minLength: 8)
            Text(value)
                .font(Typo.meta)
                .foregroundStyle(Palette.textTertiary)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }
}

/// A read-only key/value pair, for the panels that report a state.
struct SettingsDetailRow: View {
    var key: String
    var value: String
    var mono: Bool = false

    var body: some View {
        KeyValueRow(key: key, value: value, mono: mono)
    }
}

// MARK: - Formatting

enum SettingsFormat {
    static func tokens(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000) }
        return String(count)
    }

    static func cost(_ usd: Double) -> String {
        guard usd > 0 else { return "$0.00" }
        if usd < 0.01 { return String(format: "$%.4f", usd) }
        return String(format: "$%.2f", usd)
    }

    static func bytes(_ count: Int) -> String {
        if count >= 1_048_576 { return String(format: "%.1f MB", Double(count) / 1_048_576) }
        if count >= 1_024 { return String(format: "%.1f KB", Double(count) / 1_024) }
        return "\(count) B"
    }

    /// A percentage from a 0…1 fraction, the shape the plan gauges carry.
    static func percent(_ fraction: Double) -> String {
        "\(Int((max(0, min(1, fraction)) * 100).rounded()))%"
    }
}
