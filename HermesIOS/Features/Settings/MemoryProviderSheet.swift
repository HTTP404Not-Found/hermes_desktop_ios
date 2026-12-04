import SwiftUI

/// An external memory provider's credentials.
///
/// The form is generated from the provider's own field descriptors, so a
/// provider that asks for one key and a provider that asks for five both
/// render without this file knowing anything about them.
struct MemoryProviderSheet: View {
    let provider: String
    let memory: MemorySettingsStore

    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings

    @State private var drafts: [String: String] = [:]
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            List {
                if let config = memory.providerConfig {
                    if let description = config.fields?.first?.description, config.fields?.count == 1 {
                        Text(description)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                    ForEach(config.fields ?? []) { field in
                        fieldRow(field)
                    }
                    if let url = config.docsUrl, !url.isEmpty, let parsed = URL(string: url) {
                        Link(destination: parsed) {
                            Label("說明文件", systemImage: "book.closed")
                                .font(Typo.body)
                        }
                    }
                } else if memory.isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    EmptyStateView(
                        systemImage: "cube.transparent",
                        title: "沒有可設定的欄位",
                        message: "這個記憶提供者不需要憑證，或這個後端版本不支援外部記憶設定。"
                    )
                }

                if let errorMessage = memory.errorMessage {
                    Section {
                        InlineBanner(kind: .error, title: "發生錯誤", message: errorMessage)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(provider)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("儲存") {
                        Task { await save() }
                    }
                    .disabled(memory.isWorking || memory.providerConfig == nil)
                }
            }
            .task {
                await memory.configure(with: settings)
                guard !didLoad else { return }
                didLoad = true
                await memory.loadProviderConfig(provider)
            }
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: SettingsMemoryProviderConfig.Field) -> some View {
        switch field.kind {
        case "bool":
            Toggle(field.displayLabel, isOn: Binding(
                get: { (drafts[field.key] ?? field.value ?? "false") == "true" },
                set: { drafts[field.key] = String($0) }
            ))
        case "number":
            HStack(spacing: 10) {
                Text(field.displayLabel)
                Spacer(minLength: 8)
                TextField(field.placeholder ?? "數值", text: binding(for: field))
                    .font(Typo.field)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
            }
        case "select":
            Picker(field.displayLabel, selection: binding(for: field)) {
                ForEach(field.options ?? [], id: \.value) { option in
                    Text(option.label ?? option.value ?? "").tag(option.value ?? "")
                }
            }
            .pickerStyle(.menu)
        case "secret":
            SecureField(field.placeholder ?? field.displayLabel, text: binding(for: field))
                .font(Typo.field)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        default:
            TextField(field.placeholder ?? field.displayLabel, text: binding(for: field))
                .font(Typo.field)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
    }

    private func binding(for field: SettingsMemoryProviderConfig.Field) -> Binding<String> {
        Binding(
            get: { drafts[field.key] ?? field.value ?? "" },
            set: { drafts[field.key] = $0 }
        )
    }

    private func save() async {
        var values: [String: String] = [:]
        for field in memory.providerConfig?.fields ?? [] {
            guard let draft = drafts[field.key] else { continue }
            values[field.key] = draft
        }
        await memory.saveProviderConfig(provider, values: values)
        if memory.errorMessage == nil {
            dismiss()
        }
    }
}
