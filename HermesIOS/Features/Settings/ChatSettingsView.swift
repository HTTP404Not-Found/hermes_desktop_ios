import SwiftUI

/// The chat screen — the desktop's "Chat" page.
///
/// The desktop's chat section holds four config keys (app/settings/
/// constants.ts): display.personality, timezone, display.show_reasoning and
/// agent.image_input_mode, split into a behaviour and an attachments subpage
/// (config-subpages.ts). Every row writes the gateway's config record, so the
/// desktop and the phone read the same values.
struct ChatSettingsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var config = SettingsStore()

    var body: some View {
        List {
            behaviorSection
            attachmentsSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("聊天")
        .task {
            await config.configure(with: settings)
            await config.load()
        }
        .refreshable { await config.load() }
    }

    // MARK: - Sections

    private var behaviorSection: some View {
        Section {
            personalityRow
            SettingsConfigField(
                store: config,
                path: "timezone",
                title: "時區",
                subtitle: "Hermes 需要本機時間上下文時使用。留空則使用系統時區。"
            )
            reasoningRow
        } header: {
            SettingsSectionLabel(title: "行為")
        }
    }

    private var attachmentsSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "agent.image_input_mode",
                title: "圖片附件",
                subtitle: "控制圖片附件如何傳送給模型。",
                options: imageInputOptions
            )
        } header: {
            SettingsSectionLabel(title: "附件")
        }
    }

    // MARK: - Personality

    /// The personality picker: the built-in names plus the ones the config
    /// defines, minus the spellings the runtime treats as "no personality"
    /// (lib/personalities.ts NEUTRAL_PERSONALITY_NAMES).
    private var personalityRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("人格")
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                Text("新工作階段的預設助手風格。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
            Spacer(minLength: 8)
            Picker("人格", selection: Binding(
                get: { config.string(at: "display.personality") ?? "" },
                set: { newValue in
                    Task { await config.set("display.personality", to: .string(newValue)) }
                }
            )) {
                Text("無").tag("")
                ForEach(personalityOptions, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
            .pickerStyle(.menu)
        }
    }

    private var personalityOptions: [String] {
        var names = ChatSettingsView.builtinPersonalities
        for block in ["personalities", "agent.personalities"] {
            if case .object(let fields)? = config.value(at: block) {
                names.append(contentsOf: fields.keys.map { ChatSettingsView.foldPersonality($0) })
            }
        }
        var seen = Set<String>()
        var options: [String] = []
        for name in names {
            guard !name.isEmpty, seen.insert(name).inserted else { continue }
            options.append(name)
        }
        // A value the gateway holds stays listed, even when the schema does
        // not know the name.
        let current = ChatSettingsView.foldPersonality(config.string(at: "display.personality") ?? "")
        if !current.isEmpty, !options.contains(current) {
            options.insert(current, at: 0)
        }
        return options
    }

    /// The runtime folds a personality name before resolving it — trim,
    /// lowercase, neutral spellings to nothing (lib/personalities.ts).
    static func foldPersonality(_ name: String) -> String {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return neutralPersonalities.contains(key) ? "" : key
    }

    /// The spellings that never resolve to a personality; the runtime owns
    /// this list (hermes_cli/personality.py NEUTRAL_PERSONALITY_NAMES).
    static let neutralPersonalities: Set<String> = ["", "none", "default", "neutral"]

    /// The built-in personality names (lib/personalities.ts, mirroring
    /// hermes_cli/personality.py).
    static let builtinPersonalities = [
        "helpful", "concise", "technical", "creative", "teacher", "kawaii",
        "catgirl", "pirate", "shakespeare", "surfer", "noir", "uwu",
        "philosopher", "hype"
    ]

    // MARK: - Reasoning

    /// The reasoning switch writes the shared gateway value *and* the
    /// phone's own switch: the desktop's row is the shared config, while the
    /// phone renders reasoning from its local setting, so a phone that only
    /// wrote the shared value would show no change.
    private var reasoningRow: some View {
        Toggle(isOn: Binding(
            get: { config.bool(at: "display.show_reasoning") ?? settings.showReasoning },
            set: { newValue in
                settings.showReasoning = newValue
                Task { await config.set("display.show_reasoning", to: .bool(newValue)) }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("推理區塊")
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                Text("後端提供推理內容時顯示該區塊。這裡同時寫入共享設定與手機本機開關；外觀頁的開關只管手機。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
    }

    // MARK: - Image input

    /// The desktop's schema-side override for this enum field
    /// (constants.ts ENUM_OPTIONS) applies when the gateway's schema only
    /// says "string"; a schema that declares a select keeps its own options.
    private var imageInputOptions: [String]? {
        if config.schema?.field("agent.image_input_mode")?.type == "select" { return nil }
        return ["auto", "native", "text"]
    }
}
