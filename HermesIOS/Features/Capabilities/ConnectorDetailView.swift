import SwiftUI

/// One connector in full: its state, its accounts and the tools it brings.
///
/// The desktop edits the tool list in a dialog with its own save button; a
/// phone writes each toggle as it is flipped, which is what a switch expects.
struct ConnectorDetailView: View {

    var card: ConnectorCard
    var store: ConnectorStore

    @State private var query = ""

    private var current: ConnectorCard { store.card(id: card.id) ?? card }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            List {
                Section {
                    LabeledContent("類型", value: current.kind.label)
                    LabeledContent("狀態", value: current.state.label)
                    if let fact = current.fact {
                        LabeledContent("工具", value: fact)
                    }
                    if let reason = current.statusReason, !reason.isEmpty {
                        LabeledContent("原因", value: reason)
                    }
                } header: {
                    Text("連接器")
                }

                if let details = current.details, !details.isEmpty {
                    Section {
                        Text(details)
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textSecondary)
                    } header: {
                        Text("說明")
                    }
                }

                if current.residency == .local {
                    Section {
                        Toggle(isOn: Binding(
                            get: { current.isEnabled },
                            set: { next in Task { await store.setLocalEnabled(current, enabled: next) } }
                        )) {
                            Label("啟用這個伺服器", systemImage: "power")
                        }
                        if let target = targetText, !target.isEmpty {
                            KeyValueRow(key: "位址", value: target, mono: true)
                        }
                    } header: {
                        Text("本機伺服器")
                    }
                }

                if !current.accounts.isEmpty {
                    Section {
                        ForEach(current.accounts) { account in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(account.displayName)
                                    .font(Typo.body)
                                    .foregroundStyle(Palette.textPrimary)
                                Text(account.status)
                                    .font(Typo.meta)
                                    .foregroundStyle(Palette.textTertiary)
                            }
                            .padding(.vertical, 2)
                        }
                    } header: {
                        Text("帳號")
                    }
                }

                toolsSection
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜尋工具")
        .toolbar { toolbar }
        .task { await store.loadTools(for: current) }
    }

    // MARK: - Tools

    @ViewBuilder
    private var toolsSection: some View {
        Section {
            if store.toolsLoadingIDs.contains(current.id) {
                HStack(spacing: Metrics.space2) {
                    ProgressView().controlSize(.small)
                    Text("正在讀取工具…")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                }
            } else if let error = store.toolsError {
                InlineBanner(kind: .error, title: "讀不到工具", message: error)
                    .listRowBackground(Color.clear)
                Button("再試一次") {
                    Task { await store.loadTools(for: current, refresh: true) }
                }
                .font(Typo.meta)
            } else if tools.isEmpty {
                Text("這個連接器沒有回報任何工具。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(tools) { tool in
                    toolRow(tool)
                }
            }
        } header: {
            Text("工具")
        } footer: {
            if !tools.isEmpty {
                Text("關閉的工具不會提供給代理使用。")
            }
        }
    }

    private func toolRow(_ tool: ConnectorToolRow) -> some View {
        Toggle(isOn: Binding(
            get: { isToolEnabled(tool) },
            set: { next in
                Task {
                    if current.residency == .hosted {
                        await store.setHostedTool(tool, card: current, enabled: next)
                    } else {
                        await store.setLocalTool(tool, card: current, enabled: next)
                    }
                }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tool.name)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    if tool.deprecated == true {
                        TagPill(text: "已棄用", tint: Palette.badgeAmber)
                    }
                    if let facet = tool.facet {
                        TagPill(text: facet, tint: Palette.textTertiary)
                    }
                }
                if !tool.description.isEmpty {
                    Text(tool.description)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(3)
                }
            }
        }
        .disabled(store.busyIDs.contains(current.id))
    }

    private var tools: [ConnectorToolRow] {
        let all = store.toolLists[current.id] ?? []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(trimmed)
                || $0.description.localizedCaseInsensitiveContains(trimmed)
        }
    }

    private func isToolEnabled(_ tool: ConnectorToolRow) -> Bool {
        if current.residency == .hosted {
            return !store.currentDisabledTools(current).contains(tool.slug)
        }
        return store.isLocalToolEnabled(tool, card: current)
    }

    private var targetText: String? {
        guard let detail = store.localServerTarget(current.slug) else { return nil }
        return detail
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if let verb = current.verb {
                    Button {
                        Task { await store.runVerb(current) }
                    } label: {
                        Label(verb.label, systemImage: verb.systemImage)
                    }
                }
                Button {
                    Task { await store.loadTools(for: current, refresh: true) }
                } label: {
                    Label("重新整理", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多動作")
        }
    }
}
