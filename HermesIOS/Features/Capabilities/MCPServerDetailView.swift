import SwiftUI
import UIKit

/// One MCP server: how the gateway reaches it and what it answers with.
struct MCPServerDetailView: View {
    let server: McpServerSummary
    let store: CapabilitiesStore

    @State private var probe: McpProbeResult?
    @State private var isProbing = false
    @State private var errorMessage: String?
    @State private var busyTool: String?

    private var current: McpServerSummary {
        store.mcpServers.first(where: { $0.name == server.name }) ?? server
    }

    private var state: McpServerState {
        McpServerState.resolve(server: current, probe: probe ?? store.probes[current.name])
    }

    /// The filter that decides which of the server's tools the agent gets.
    private var filter: McpToolsFilter {
        store.toolFilters[current.name] ?? McpToolsFilter(include: nil, exclude: nil)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                header

                if let error = errorMessage {
                    InlineBanner(kind: .error, title: "測試失敗", message: error)
                } else if let failure = probe?.error, probe?.ok != true, !failure.isEmpty {
                    InlineBanner(kind: .error, title: "測試失敗", message: failure)
                }

                endpointSection
                probeSection
            }
            .frame(maxWidth: Metrics.columnPage)
            .padding(Metrics.gutter)
        }
        .background(Palette.canvas)
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // The list may already have probed this server; reuse the answer
            // instead of connecting a second time.
            probe = store.probes[current.name]
            await store.loadToolFilters()
        }
        .safeAreaInset(edge: .bottom) { actionBar }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    UIPasteboard.general.string = current.endpointLabel
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .accessibilityLabel("複製端點")
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            Text(current.name)
                .font(Typo.displaySM)
                .foregroundStyle(Palette.textPrimary)

            HStack(spacing: 6) {
                StatusChip(text: state.title, kind: state.chip)
                TagPill(text: current.transportLabel, systemImage: "arrow.left.arrow.right", tint: Palette.textSecondary)
                if current.isEnabled {
                    StatusChip(text: "已啟用", kind: .running)
                } else {
                    StatusChip(text: "已停用", kind: .empty)
                }
            }
        }
    }

    // MARK: - Sections

    private var endpointSection: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("連線資訊")
                if let url = current.url, !CapabilityText.trimmed(url).isEmpty {
                    KeyValueRow(key: "網址", value: url, mono: true)
                }
                if let command = current.command, !CapabilityText.trimmed(command).isEmpty {
                    KeyValueRow(key: "指令", value: command, mono: true)
                }
                let args = (current.args ?? []).filter { !$0.isEmpty }
                if !args.isEmpty {
                    KeyValueRow(key: "參數", value: args.joined(separator: " "), mono: true)
                }
                if CapabilityText.trimmed(current.url).isEmpty && CapabilityText.trimmed(current.command).isEmpty {
                    Text("閘道器沒有回報這個伺服器的連線資訊。")
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
        }
    }

    @ViewBuilder
    private var probeSection: some View {
        let result = probe ?? store.probes[current.name]
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader(
                    "工具",
                    subtitle: result == nil ? "尚未測試" : "點一下可以切換代理是否使用這個工具"
                )

                if let result {
                    if let error = result.error, !error.isEmpty {
                        Text(error)
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.badgeRed)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    let tools = result.tools ?? []
                    if tools.isEmpty {
                        Text("這個伺服器沒有回報任何工具。")
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textTertiary)
                    } else {
                        if let filterError = store.toolFilterError {
                            InlineBanner(kind: .warning, title: "無法讀取工具設定", message: filterError)
                        }
                        ForEach(tools) { tool in
                            toolRow(tool)
                        }
                    }

                    if let prompts = result.prompts, prompts > 0 {
                        KeyValueRow(key: "提示", value: "\(prompts)")
                    }
                    if let resources = result.resources, resources > 0 {
                        KeyValueRow(key: "資源", value: "\(resources)")
                    }
                } else {
                    Text("按下面的「測試連線」，讓閘道器實際連一次這個伺服器。")
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
        }
    }

    // MARK: - Actions

    /// One tool row: what the tool does and whether the agent may call it.
    private func toolRow(_ tool: McpProbeTool) -> some View {
        Button {
            Task { await toggle(tool) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: filter.isEnabled(tool.name) ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(filter.isEnabled(tool.name) ? Palette.badgeGreen : Palette.textQuaternary)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(tool.name)
                        .font(Typo.mono)
                        .foregroundStyle(Palette.textPrimary)
                    if let description = tool.description, !description.isEmpty {
                        Text(description)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)

                if busyTool == tool.name {
                    ProgressView().controlSize(.small)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busyTool != nil || store.toolFilterError != nil)
    }

    private var actionBar: some View {
        VStack(spacing: Metrics.space2) {
            PrimaryButton(
                title: "測試連線",
                systemImage: "bolt.horizontal",
                accent: Primitive.violet,
                isLoading: isProbing
            ) {
                Task { await runProbe() }
            }

            SecondaryButton(
                title: current.isEnabled ? "停用伺服器" : "啟用伺服器",
                systemImage: current.isEnabled ? "pause.circle" : "play.circle"
            ) {
                Task { await store.setMcpServerEnabled(current, enabled: !current.isEnabled) }
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, Metrics.space2)
        .padding(.bottom, Metrics.space2)
        .background(.bar)
    }

    // MARK: - Loading

    private func runProbe() async {
        isProbing = true
        errorMessage = nil
        defer { isProbing = false }

        // The store keeps the answer, so the list reads the same probe
        // instead of connecting to the server a second time.
        await store.probe(current)
        probe = store.probes[current.name]
    }

    private func toggle(_ tool: McpProbeTool) async {
        busyTool = tool.name
        errorMessage = nil
        defer { busyTool = nil }

        await store.setToolEnabled(current, tool: tool.name)
    }
}
