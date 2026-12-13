import SwiftUI

/// The provider → model picker, as a sheet.
///
/// The desktop's `ModelSelect` groups the catalog by provider and the phone
/// keeps that grouping: a provider carries its own authentication state, so
/// the models it offers have to be read next to it.
struct SettingsModelPicker: View {
    var title: String = "選擇模型"
    /// Called with the provider and the model that were chosen.
    var onPick: (String, String) -> Void

    @Environment(HermesStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var isSwitching = false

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
                ForEach(providers) { provider in
                    Section {
                        ForEach(models(of: provider), id: \.self) { model in
                            Button {
                                pick(provider: provider, model: model)
                            } label: {
                                row(provider: provider, model: model)
                            }
                            .buttonStyle(.plain)
                            .disabled(isSwitching)
                        }
                    } header: {
                        HStack(spacing: 6) {
                            Text(ModelDisplay.providerDisplayNames[provider.slug.lowercased()] ?? provider.displayName)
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
            .navigationTitle(title)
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

    private func row(provider: ModelOptionProvider, model: String) -> some View {
        let parts = ModelDisplay.displayParts(model)
        return HStack(spacing: 11) {
            InitialsAvatar(name: model, size: 30, seed: UInt64(abs(model.hashValue)))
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
        }
        .contentShape(Rectangle())
    }

    private func pick(provider: ModelOptionProvider, model: String) {
        isSwitching = true
        onPick(provider.slug, model)
        isSwitching = false
        dismiss()
    }
}
