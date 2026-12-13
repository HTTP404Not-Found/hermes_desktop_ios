import SwiftUI

/// Model picker — the desktop's model menu, as a sheet.
///
/// The gateway groups models by provider, and a provider can be
/// unauthenticated or carry a warning; both facts belong next to the model
/// name, so the sheet lists one section per provider instead of a flat list.
struct ModelPickerSheet: View {
    @Environment(HermesStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var isSwitching = false
    @State private var reasoningError: String?

    private var providers: [ModelOptionProvider] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return store.modelProviders }
        return store.modelProviders.filter { provider in
            provider.displayName.localizedCaseInsensitiveContains(trimmed)
                || (provider.models ?? []).contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                reasoningSection
                ForEach(providers) { provider in
                    Section {
                        ForEach(models(of: provider), id: \.self) { model in
                            Button {
                                Task {
                                    isSwitching = true
                                    await store.switchModel(provider: provider.slug, model: model)
                                    isSwitching = false
                                    dismiss()
                                }
                            } label: {
                                row(model: model, provider: provider)
                            }
                            .buttonStyle(.plain)
                            .disabled(isSwitching)
                        }
                    } header: {
                        HStack(spacing: 6) {
                            Text(ModelDisplay.providerDisplayNames[provider.slug.lowercased()] ?? provider.displayName)
                            if provider.isCurrent == true {
                                StatusChip(text: "使用中", kind: .running)
                            }
                            if provider.authenticated == false {
                                StatusChip(text: "未驗證", kind: .warning)
                            }
                        }
                    } footer: {
                        if let warning = provider.warning, !warning.isEmpty {
                            Text(warning)
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, prompt: "搜尋模型")
            .overlay {
                if store.modelProviders.isEmpty {
                    EmptyStateView(
                        systemImage: "cube.transparent",
                        title: "尚未載入模型",
                        message: "連線到 Hermes 伺服器後，這裡會列出可用的模型。",
                        actionTitle: "重新載入"
                    ) {
                        Task { await store.loadModelInfo() }
                    }
                } else if providers.isEmpty {
                    EmptyStateView(
                        systemImage: "magnifyingglass",
                        title: "找不到模型",
                        message: "換個關鍵字試試。"
                    )
                }
            }
            .navigationTitle("選擇模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func models(of provider: ModelOptionProvider) -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = provider.models ?? []
        guard !trimmed.isEmpty else { return all }
        let matched = all.filter { $0.localizedCaseInsensitiveContains(trimmed) }
        return matched.isEmpty ? all : matched
    }

    private func row(model: String, provider: ModelOptionProvider) -> some View {
        let parts = ModelDisplay.displayParts(model)
        return HStack(spacing: 11) {
            InitialsAvatar(
                name: model,
                size: 30,
                seed: UInt64(abs(model.hashValue))
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(parts.name)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    if !parts.tag.isEmpty {
                        Text(parts.tag)
                            .font(Typo.caption)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
                if let source = provider.source, !source.isEmpty {
                    Text(source)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
            Spacer(minLength: 0)
            if isCurrent(model, provider: provider) {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Primitive.blue)
            }
        }
        .contentShape(Rectangle())
    }

    /// The desktop's currentPickerSelection rule: the focused session's
    /// complete pair wins over the profile default, so the checkmark sits on
    /// what the conversation is actually running.
    private func isCurrent(_ model: String, provider: ModelOptionProvider) -> Bool {
        if let id = store.currentSessionID,
           let live = store.sessionLiveModels[id], !live.model.isEmpty {
            return live.model == model
                && (live.provider.isEmpty || live.provider == provider.slug)
        }
        return store.selectedModelID == model
    }

    // MARK: - Reasoning

    /// The session's live reasoning state, as session.info reports it.
    private var liveReasoning: HermesStore.SessionLiveReasoning? {
        guard let id = store.currentSessionID else { return nil }
        return store.sessionLiveReasoning[id]
    }

    private var reasoningSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 8)], spacing: 8) {
                ForEach(ModelDisplay.reasoningLevels, id: \.effort) { level in
                    reasoningChip(level.effort, label: level.label)
                }
            }
            if let note = reasoningNote {
                Text(note)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
            if let reasoningError {
                InlineBanner(kind: .error, title: "思考程度切換失敗", message: reasoningError)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
        } header: {
            SettingsSectionLabel(title: "思考程度")
        } footer: {
            Text("只套用到這個對話，並以閘道器的回報為準；新的對話跟隨模型預設。")
        }
    }

    private func reasoningChip(_ effort: String, label: String) -> some View {
        let isSelected = liveReasoning?.effort == effort
        return Button {
            Task {
                if await store.setSessionReasoning(effort: effort) {
                    reasoningError = nil
                } else {
                    reasoningError = store.lastError ?? "切換失敗，請重試。"
                }
            }
        } label: {
            Text(label)
                .font(Typo.subhead.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Palette.textPrimary : Palette.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
                .background {
                    Capsule()
                        .fill(isSelected ? Primitive.blue.opacity(0.18) : Palette.fill8)
                        .overlay {
                            if isSelected {
                                Capsule().strokeBorder(Primitive.blue, lineWidth: 1)
                            }
                        }
                }
        }
        .buttonStyle(.plain)
        .disabled(isSwitching)
    }

    private var reasoningNote: String? {
        guard let live = liveReasoning else { return nil }
        if live.effort.isEmpty {
            return "目前跟隨模型預設。"
        }
        if !live.wire.isEmpty, live.wire != live.effort {
            return "目前：" + ModelDisplay.effortLabel(live.effort)
                + "（這條路線實際上以「" + ModelDisplay.effortLabel(live.wire) + "」送出）"
        }
        return "目前：" + ModelDisplay.effortLabel(live.effort)
    }
}
