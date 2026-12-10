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
                            Text(provider.displayName)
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
        HStack(spacing: 11) {
            InitialsAvatar(
                name: model,
                size: 30,
                seed: UInt64(abs(model.hashValue))
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(model)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                if let source = provider.source, !source.isEmpty {
                    Text(source)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
            Spacer(minLength: 0)
            if store.selectedModelID == model {
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Primitive.blue)
            }
        }
        .contentShape(Rectangle())
    }
}
