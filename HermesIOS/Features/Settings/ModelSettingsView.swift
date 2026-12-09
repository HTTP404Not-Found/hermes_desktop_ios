import SwiftUI

/// The model screen — the desktop's "Model" page.
///
/// The main slot, the fallback chain and the per-task auxiliary assignments
/// are three different writes on the gateway: the main slot and an auxiliary
/// task go through `POST /api/model/set`, the fallback chain is a config
/// list.
struct ModelSettingsView: View {
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings

    @State private var config = SettingsStore()
    @State private var models = ModelSettingsStore()
    @State private var isPickingMain = false
    @State private var isPickingFallback = false
    @State private var pendingConfirmation: Confirmation?

    private struct Confirmation: Identifiable {
        let id = UUID()
        let message: String
        let provider: String
        let model: String
    }

    var body: some View {
        List {
            mainSection
            fallbackSection
            auxiliarySection
            moaSection
            reasoningSection
            contextSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("模型")
        .task {
            await config.configure(with: settings)
            await models.configure(with: settings)
            await load()
        }
        .refreshable { await load() }
        .sheet(isPresented: $isPickingMain) {
            SettingsModelPicker(title: "選擇主要模型") { provider, model in
                Task { await applyMain(provider: provider, model: model) }
            }
        }
        .sheet(isPresented: $isPickingFallback) {
            SettingsModelPicker(title: "選擇備援模型") { provider, model in
                Task { await addFallback(provider: provider, model: model) }
            }
        }
        .confirmationDialog(
            "確認使用這個模型？",
            isPresented: Binding(
                get: { pendingConfirmation != nil },
                set: { if !$0 { pendingConfirmation = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let pending = pendingConfirmation {
                Button("確定使用", role: .destructive) {
                    Task {
                        await applyMain(
                            provider: pending.provider,
                            model: pending.model,
                            confirmed: true
                        )
                    }
                }
                Button("取消", role: .cancel) { pendingConfirmation = nil }
            }
        } message: {
            Text(pendingConfirmation?.message ?? "")
        }
    }

    // MARK: - Loading

    private func load() async {
        await config.load()
        await models.load(provider: store.modelInfo?.provider)
        if store.modelProviders.isEmpty {
            await store.loadModelInfo()
        }
    }

    // MARK: - Main model

    private var mainSection: some View {
        Section {
            Button {
                isPickingMain = true
            } label: {
                HStack {
                    Text("主要模型")
                    Spacer()
                    Text(mainModelLabel)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                }
            }

            if let info = store.modelInfo {
                SettingsDetailRow(key: "供應商", value: info.provider ?? "—")
                SettingsDetailRow(
                    key: "有效情境長度",
                    value: info.effectiveContextLength.map { SettingsFormat.tokens($0) } ?? "未知"
                )
            }

            if let recommended = models.recommended,
               let model = recommended.model, !model.isEmpty {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("建議的預設模型")
                        Text(recommended.freeTier == true ? "\(model)（免費層）" : model)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                    Spacer()
                    Button("使用") {
                        Task {
                            await applyMain(
                                provider: recommended.provider ?? store.modelInfo?.provider ?? "",
                                model: model
                            )
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            if let notice = models.notice {
                Text(notice)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
            }
        } header: {
            SettingsSectionLabel(title: "主要模型")
        } footer: {
            Text("切換模型會套用到之後新開的對話；進行中的對話請用對話中的 /model 指令。")
        }
    }

    // MARK: - Mixture of agents

    private var moaSection: some View {
        Section {
            NavigationLink {
                ModelMoAView()
            } label: {
                HStack {
                    Text("混合代理")
                    Spacer()
                    Text(moaSummary)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                }
            }
        } header: {
            SettingsSectionLabel(title: "混合代理")
        } footer: {
            Text("讓幾個模型各自回答，再由一個模型彙整成最終答案。")
        }
    }

    private var moaSummary: String {
        guard !models.moaPresets.isEmpty else { return "尚未設定" }
        if let name = models.moaDefault, !name.isEmpty {
            return "\(models.moaPresets.count) 組 · 預設 \(name)"
        }
        return "\(models.moaPresets.count) 組"
    }

    private var mainModelLabel: String {
        if let model = models.auxiliary?.main?.model, !model.isEmpty { return model }
        if let model = store.modelInfo?.model, !model.isEmpty { return model }
        return "尚未設定"
    }

    private func applyMain(provider: String, model: String, confirmed: Bool = false) async {
        guard let response = await models.applyMain(
            provider: provider,
            model: model,
            confirmed: confirmed
        ) else { return }
        if response.confirmRequired == true {
            pendingConfirmation = Confirmation(
                message: response.confirmMessage ?? "這個模型可能會產生較高的費用。",
                provider: provider,
                model: model
            )
            return
        }
        await store.loadModelInfo()
        await load()
    }

    // MARK: - Fallbacks

    private var fallbackSection: some View {
        Section {
            let entries = fallbackEntries
            if entries.isEmpty {
                Text("尚未設定備援模型。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.model)
                                .font(Typo.body)
                                .foregroundStyle(Palette.textPrimary)
                            Text(entry.provider)
                                .font(Typo.meta)
                                .foregroundStyle(Palette.textTertiary)
                        }
                        Spacer()
                        Button {
                            Task { await removeFallback(at: index) }
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(Palette.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                isPickingFallback = true
            } label: {
                Label("新增備援模型", systemImage: "plus.circle.fill")
                    .font(Typo.body)
            }
        } header: {
            SettingsSectionLabel(title: "備援模型")
        } footer: {
            Text("主要模型失敗時，代理會依序試用這些模型。")
        }
    }

    /// The fallback chain, as the gateway stores it: a list of
    /// `{provider, model}` entries.
    private var fallbackEntries: [(provider: String, model: String)] {
        guard let items = config.list(at: "fallback_providers") else { return [] }
        return items.compactMap { item in
            guard case .object(let fields) = item else { return nil }
            let provider = fields["provider"]?.string ?? ""
            let model = fields["model"]?.string ?? ""
            guard !provider.isEmpty, !model.isEmpty else { return nil }
            return (provider, model)
        }
    }

    private func addFallback(provider: String, model: String) async {
        var entries: [HermesValue] = fallbackEntries.map {
            .object(["provider": .string($0.provider), "model": .string($0.model)])
        }
        entries.append(.object(["provider": .string(provider), "model": .string(model)]))
        await config.set("fallback_providers", to: .array(entries))
    }

    private func removeFallback(at index: Int) async {
        var entries: [HermesValue] = fallbackEntries.map {
            .object(["provider": .string($0.provider), "model": .string($0.model)])
        }
        guard entries.indices.contains(index) else { return }
        entries.remove(at: index)
        await config.set("fallback_providers", to: .array(entries))
    }

    // MARK: - Auxiliary

    private var auxiliarySection: some View {
        Section {
            if let tasks = models.auxiliary?.tasks, !tasks.isEmpty {
                ForEach(tasks) { task in
                    NavigationLink {
                        AuxiliaryModelEditor(task: task)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(task.label ?? task.task)
                                .font(Typo.body)
                                .foregroundStyle(Palette.textPrimary)
                            Text(auxiliarySubtitle(task))
                                .font(Typo.meta)
                                .foregroundStyle(Palette.textTertiary)
                                .lineLimit(1)
                        }
                    }
                }
            } else if models.isLoading {
                ProgressView().controlSize(.small)
            } else {
                Text("這個後端沒有回報輔助模型。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        } header: {
            SettingsSectionLabel(title: "輔助模型")
        } footer: {
            Text("摘要、壓縮、標題生成等工作各自使用的小模型；留空就跟著主要模型。")
        }
    }

    private func auxiliarySubtitle(_ task: SettingsAuxiliaryModels.Task) -> String {
        let model = (task.model?.isEmpty == false) ? task.model! : "跟隨主要模型"
        let provider = (task.provider?.isEmpty == false) ? task.provider! : "auto"
        return "\(provider) · \(model)"
    }

    // MARK: - Reasoning & context

    private var reasoningSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "agent.reasoning_effort",
                title: "推理強度",
                subtitle: "主要模型思考的程度",
                emptyOption: "（沿用模型預設）"
            )
        } header: {
            SettingsSectionLabel(title: "推理")
        }
    }

    private var contextSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "model_context_length",
                title: "情境長度",
                subtitle: "0 表示由模型 metadata 自動偵測",
                placeholder: "0"
            )
        } header: {
            SettingsSectionLabel(title: "情境")
        }
    }
}

// MARK: - Auxiliary editor

/// One auxiliary task's model, provider and reasoning effort.
struct AuxiliaryModelEditor: View {
    let task: SettingsAuxiliaryModels.Task

    @Environment(AppSettings.self) private var settings
    @State private var models = ModelSettingsStore()
    @State private var provider = ""
    @State private var model = ""
    @State private var reasoningEffort = ""
    @State private var isPicking = false
    @State private var didLoad = false

    var body: some View {
        List {
            Section {
                Button {
                    isPicking = true
                } label: {
                    HStack {
                        Text("模型")
                        Spacer()
                        Text(model.isEmpty ? "跟隨主要模型" : model)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            } header: {
                SettingsSectionLabel(title: "模型")
            } footer: {
                if let hint = task.hint, !hint.isEmpty {
                    Text(hint)
                }
            }

            Section {
                Picker("推理強度", selection: $reasoningEffort) {
                    Text("（沿用主要模型）").tag("")
                    ForEach(SettingsFieldFallback.reasoningEfforts, id: \.self) { effort in
                        Text(effort).tag(effort)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                SettingsSectionLabel(title: "推理")
            }

            Section {
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Text("儲存")
                        Spacer()
                        if models.isWorking {
                            ProgressView().controlSize(.small)
                        }
                    }
                }
                .disabled(models.isWorking)
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(task.label ?? task.task)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await models.configure(with: settings)
            guard !didLoad else { return }
            didLoad = true
            provider = task.provider ?? ""
            model = task.model ?? ""
            reasoningEffort = task.reasoningEffort ?? ""
        }
        .sheet(isPresented: $isPicking) {
            SettingsModelPicker(title: "選擇模型") { pickedProvider, pickedModel in
                provider = pickedProvider
                model = pickedModel
            }
        }
    }

    private func save() async {
        let saved = await models.applyAuxiliary(
            task: task.task,
            provider: provider,
            model: model,
            reasoningEffort: reasoningEffort.isEmpty ? nil : reasoningEffort
        )
        if saved { await models.load() }
    }
}
