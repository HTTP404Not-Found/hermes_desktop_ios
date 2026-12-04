import SwiftUI
import UIKit

/// The MCP servers the gateway can reach.
///
/// The desktop edits them as raw JSON in a panel; a phone lists what the
/// gateway actually serves and lets the user switch it on or off.
struct MCPServersView: View {
    @Environment(AppSettings.self) private var settings

    @State private var store = CapabilitiesStore()
    @State private var query = ""

    var body: some View {
        content
            .navigationTitle("MCP 伺服器")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜尋伺服器")
            .refreshable { await store.load(settings: settings) }
            .task { await store.load(settings: settings) }
            .toolbar { toolbarContent }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.isLoading && store.mcpServers.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.mcpServers.isEmpty {
            if let error = store.errorMessage {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle",
                    title: "無法讀取 MCP 伺服器",
                    message: error,
                    actionTitle: "重新整理"
                ) {
                    Task { await store.load(settings: settings) }
                }
            } else {
                EmptyStateView(
                    systemImage: "cube.transparent",
                    title: "尚無 MCP 伺服器",
                    message: "這個閘道器還沒有接上任何外部工具伺服器。"
                )
            }
        } else {
            list
        }
    }

    private var list: some View {
        List {
            if let error = store.errorMessage {
                Section {
                    InlineBanner(kind: .warning, title: "部分內容讀取失敗", message: error)
                        .listRowInsets(EdgeInsets(top: 8, leading: Metrics.gutter, bottom: 8, trailing: Metrics.gutter))
                }
            }

            Section {
                ForEach(filteredServers) { server in
                    NavigationLink {
                        MCPServerDetailView(server: server, store: store)
                    } label: {
                        MCPServerRow(
                            server: server,
                            state: McpServerState.resolve(server: server, probe: store.probes[server.name]),
                            isProbing: store.probing.contains(server.name)
                        )
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            Task { await store.setMcpServerEnabled(server, enabled: !server.isEnabled) }
                        } label: {
                            Label(server.isEnabled ? "停用" : "啟用", systemImage: server.isEnabled ? "pause.circle" : "play.circle")
                        }
                        .tint(server.isEnabled ? Primitive.gray : Primitive.blue)
                    }
                    .swipeActions(edge: .trailing) {
                        Button {
                            Task { await store.probe(server) }
                        } label: {
                            Label("測試", systemImage: "bolt.horizontal")
                        }
                        .tint(Primitive.violet)
                        .disabled(store.probing.contains(server.name))
                    }
                    .contextMenu {
                        Button {
                            Task { await store.setMcpServerEnabled(server, enabled: !server.isEnabled) }
                        } label: {
                            Label(server.isEnabled ? "停用伺服器" : "啟用伺服器", systemImage: server.isEnabled ? "pause.circle" : "play.circle")
                        }
                        Button {
                            Task { await store.probe(server) }
                        } label: {
                            Label("測試連線", systemImage: "bolt.horizontal")
                        }
                        Button {
                            UIPasteboard.general.string = server.endpointLabel
                        } label: {
                            Label("複製端點", systemImage: "doc.on.doc")
                        }
                    }
                }
            } header: {
                Text("伺服器")
            }
        }
        .listStyle(.insetGrouped)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button {
                    Task { await store.probeAll() }
                } label: {
                    Label("測試全部連線", systemImage: "bolt.horizontal")
                }
                .disabled(!store.probing.isEmpty || store.mcpServers.isEmpty)

                Button {
                    Task { await store.load(settings: settings) }
                } label: {
                    Label("重新整理", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
        }
    }

    private var filteredServers: [McpServerSummary] {
        let needle = CapabilityText.trimmed(query).lowercased()
        return store.mcpServers
            .filter { server in
                guard !needle.isEmpty else { return true }
                return server.name.lowercased().contains(needle)
                    || server.transportLabel.lowercased().contains(needle)
                    || server.endpointLabel.lowercased().contains(needle)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// One MCP server row: where it lives and whether it answered.
private struct MCPServerRow: View {
    let server: McpServerSummary
    let state: McpServerState
    let isProbing: Bool

    var body: some View {
        HStack(spacing: 10) {
            if isProbing {
                ProgressView().controlSize(.small)
            } else {
                StatusDot(color: state.tint)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(server.name)
                    .font(Typo.body.weight(.semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)

                Text(server.endpointLabel)
                    .font(Typo.monoSmall)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 6) {
                    StatusChip(text: state.title, kind: state.chip)
                    TagPill(text: server.transportLabel, tint: Palette.textSecondary)
                    if let tools = server.tools, !tools.isEmpty {
                        TagPill(text: "\(tools.count) 個工具", systemImage: "hammer", tint: Palette.textSecondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
