import SwiftUI

/// One toolset: the tools it brings, the provider it runs on and the
/// model that provider uses.
struct ToolsetDetailView: View {
    let toolset: ToolsetInfo
    let store: CapabilitiesStore

    @State private var config: ToolsetConfigResponse?
    @State private var models: ToolsetModelsResponse?
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var busyKey: String?

    private var current: ToolsetInfo {
        store.toolsets.first(where: { $0.name == toolset.name }) ?? toolset
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                header

                if let error = errorMessage {
                    InlineBanner(kind: .error, title: "讀取失敗", message: error)
                }

                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, Metrics.space6)
                } else {
                    toolsSection
                    providersSection
                    modelsSection
                }
            }
            .frame(maxWidth: Metrics.columnPage)
            .padding(Metrics.gutter)
        }
        .background(Palette.canvas)
        .navigationTitle(current.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .safeAreaInset(edge: .bottom) { actionBar }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            Text(current.displayTitle)
                .font(Typo.displaySM)
                .foregroundStyle(Palette.textPrimary)

            if let description = current.description, !CapabilityText.trimmed(description).isEmpty {
                Text(description)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 6) {
                StatusChip(
                    text: current.isEnabled ? "已啟用" : "已停用",
                    kind: current.isEnabled ? .running : .empty
                )
                if current.configured == false {
                    StatusChip(text: "需要金鑰", kind: .warning)
                }
                if let active = config?.activeProvider, !active.isEmpty {
                    TagPill(text: active, systemImage: "checkmark.seal", tint: Palette.badgeGreen)
                }
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private var toolsSection: some View {
        if !current.toolNames.isEmpty {
            SurfaceCard {
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    SectionHeader("工具", subtitle: "\(current.toolNames.count) 個")
                    ToolsetTagRow(tags: current.toolNames.map { TagPill(text: $0, tint: Palette.textSecondary) })
                }
            }
        }
    }

    @ViewBuilder
    private var providersSection: some View {
        let providers = config?.providers ?? []
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader("服務商")
                if providers.isEmpty {
                    Text("這個工具集沒有可選的服務商。")
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textTertiary)
                } else {
                    ForEach(providers) { provider in
                        providerRow(provider)
                        // A provider that carries a post-setup key needs its
                        // own install hook run, the way the desktop runs it
                        // from the toolset's config panel
                        // (apps/desktop/src/app/settings/toolset-config-panel.tsx).
                        if let key = provider.postSetup, !key.isEmpty, provider.status != "ready" {
                            SecondaryButton(
                                title: busyKey == provider.id ? "安裝中" : "執行安裝設定",
                                systemImage: "wrench.and.screwdriver"
                            ) {
                                Task { await runPostSetup(provider, key: key) }
                            }
                            .disabled(busyKey != nil)
                        }
                        if provider.id != providers.last?.id {
                            Divider().overlay(Palette.separator)
                        }
                    }
                }
            }
        }
    }

    private func providerRow(_ provider: ToolsetProviderConfig) -> some View {
        Button {
            Task { await selectProvider(provider) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: provider.isActive == true ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(provider.isActive == true ? Palette.badgeGreen : Palette.textQuaternary)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(provider.name)
                            .font(Typo.ui.weight(.medium))
                            .foregroundStyle(Palette.textPrimary)
                        if let badge = provider.badge, !badge.isEmpty {
                            TagPill(text: badge, tint: Palette.textSecondary)
                        }
                        if let status = provider.statusLabel {
                            StatusChip(text: status, kind: provider.status == "ready" ? .running : .warning)
                        }
                    }

                    if let tag = provider.tag, !tag.isEmpty {
                        Text(tag)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    let missing = (provider.envVars ?? []).filter { $0.isSet != true }
                    if !missing.isEmpty {
                        Text(missing.compactMap { $0.key }.joined(separator: " · "))
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.badgeAmber)
                    }
                }

                Spacer(minLength: 0)

                if busyKey == provider.id {
                    ProgressView().controlSize(.small)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busyKey != nil || provider.isActive == true)
    }

    @ViewBuilder
    private var modelsSection: some View {
        let rows = models?.models ?? []
        if let catalog = models, catalog.hasModels == true {
            SurfaceCard {
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    SectionHeader("模型")
                    if rows.isEmpty {
                        Text("這個服務商還沒有列出模型。")
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textTertiary)
                    } else {
                        ForEach(rows) { model in
                            modelRow(model, current: catalog.current)
                            if model.id != rows.last?.id {
                                Divider().overlay(Palette.separator)
                            }
                        }
                    }
                }
            }
        }
    }

    private func modelRow(_ model: ToolsetModel, current: String?) -> some View {
        Button {
            Task { await selectModel(model) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: model.id == current ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(model.id == current ? Palette.badgeGreen : Palette.textQuaternary)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 3) {
                    Text(model.title)
                        .font(Typo.ui.weight(.medium))
                        .foregroundStyle(Palette.textPrimary)
                    if let price = model.price, !price.isEmpty {
                        Text(price)
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }

                Spacer(minLength: 0)

                if busyKey == model.id {
                    ProgressView().controlSize(.small)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busyKey != nil || model.id == current)
    }

    // MARK: - Actions

    private var actionBar: some View {
        VStack(spacing: Metrics.space2) {
            PrimaryButton(
                title: current.isEnabled ? "停用工具集" : "啟用工具集",
                systemImage: current.isEnabled ? "pause.circle" : "play.circle",
                accent: current.isEnabled ? Primitive.gray : Primitive.blue
            ) {
                Task { await store.setToolsetEnabled(current, enabled: !current.isEnabled) }
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, Metrics.space2)
        .padding(.bottom, Metrics.space2)
        .background(.bar)
    }

    // MARK: - Loading

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            config = try await store.toolsetConfig(name: current.name)
        } catch {
            errorMessage = HermesStore.describe(error)
        }

        do {
            models = try await store.toolsetModels(name: current.name, provider: config?.activeProvider)
        } catch {
            // The model catalog is an addition on top of the provider matrix;
            // a gateway without it still shows the providers.
            models = nil
        }
    }

    /// Run the provider's own install hook.
    ///
    /// The gateway spawns it as a background action and it takes minutes, so
    /// the answer is the action's name rather than a finished result.
    private func runPostSetup(_ provider: ToolsetProviderConfig, key: String) async {
        busyKey = provider.id
        errorMessage = nil
        defer { busyKey = nil }
        do {
            let action = try await store.runToolsetPostSetup(name: current.name, key: key)
            if action == nil {
                errorMessage = "閘道器沒有回應這次安裝工作。"
                return
            }
            config = try await store.toolsetConfig(name: current.name)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    private func selectProvider(_ provider: ToolsetProviderConfig) async {
        busyKey = provider.id
        errorMessage = nil
        defer { busyKey = nil }

        do {
            try await store.chooseToolsetProvider(name: current.name, provider: provider.name)
            config = try await store.toolsetConfig(name: current.name)
            models = try await store.toolsetModels(name: current.name, provider: provider.name)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    private func selectModel(_ model: ToolsetModel) async {
        busyKey = model.id
        errorMessage = nil
        defer { busyKey = nil }

        do {
            try await store.chooseToolsetModel(
                name: current.name,
                model: model.id,
                provider: models?.provider ?? config?.activeProvider
            )
            models = try await store.toolsetModels(name: current.name, provider: models?.provider)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}

/// A row of tags that wraps onto the next line.
private struct ToolsetTagRow: View {
    let tags: [TagPill]

    var body: some View {
        ToolsetTagLayout(spacing: 6) {
            ForEach(Array(tags.enumerated()), id: \.offset) { _, tag in
                tag
            }
        }
    }
}

/// The wrapping layout the tag rows need — SwiftUI's own `Layout` keeps the
/// shelf free of a third-party grid.
private struct ToolsetTagLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth > 0, rowWidth + spacing + size.width > maxWidth {
                totalHeight += rowHeight + spacing
                widest = max(widest, rowWidth)
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowWidth += (rowWidth > 0 ? spacing : 0) + size.width
                rowHeight = max(rowHeight, size.height)
            }
        }

        totalHeight += rowHeight
        widest = max(widest, rowWidth)
        return CGSize(width: min(widest, maxWidth), height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(size)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
