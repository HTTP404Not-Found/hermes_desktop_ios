import SwiftUI

/// The connector directory.
///
/// The desktop prints the connectors as cards in three sections; a phone
/// prints them as rows, and the desktop's kebab menu becomes a bottom sheet
/// with the same verbs. The list is grouped the same way, so the section
/// headers carry the same meaning.
struct ConnectorsView: View {

    @Environment(AppSettings.self) private var settings

    @State private var store = ConnectorStore()
    @State private var query = ""
    @State private var category: String?
    @State private var actionTarget: ConnectorCard?
    @State private var showAddServer = false

    private var accent: Color { settings.accent.fill }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()
            content
        }
        .navigationTitle("連接器")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜尋連接器")
        .toolbar { toolbar }
        .task { await store.load(settings) }
        .refreshable { await store.load(settings) }
        .sheet(item: $actionTarget) { card in
            ConnectorActionSheet(
                card: card,
                store: store,
                onDismiss: { actionTarget = nil }
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showAddServer) {
            AddConnectorServerSheet(store: store) { showAddServer = false }
        }
        .sheet(item: authSheet, onDismiss: {
            Task { await store.load(settings) }
        }) { sheet in
            MarketplaceSafariView(url: sheet.url)
        }
        .overlay(alignment: .top) { noticeBanner }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.isLoading && store.cards.isEmpty {
            ProgressView("正在載入連接器…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = store.errorMessage, store.cards.isEmpty {
            VStack(spacing: Metrics.space4) {
                InlineBanner(kind: .error, title: "讀不到連接器", message: error)
                SecondaryButton(title: "再試一次", systemImage: "arrow.clockwise") {
                    Task { await store.load(settings) }
                }
                .padding(.horizontal, Metrics.gutter)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if filtered.isEmpty {
            emptyState
        } else {
            connectorList
        }
    }

    private var connectorList: some View {
        List {
            if let error = store.errorMessage {
                Section {
                    InlineBanner(kind: .warning, title: "部分資料讀不到", message: error)
                        .listRowInsets(EdgeInsets(top: Metrics.space2, leading: Metrics.gutter, bottom: Metrics.space2, trailing: Metrics.gutter))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            if !store.categories.isEmpty {
                Section {
                    categoryPicker
                        .listRowInsets(EdgeInsets(top: Metrics.space2, leading: Metrics.gutter, bottom: Metrics.space2, trailing: Metrics.gutter))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            ForEach(ConnectorGroup.allCases) { group in
                let items = ConnectorStore.sorted(filtered.filter { $0.group == group })
                if !items.isEmpty {
                    Section {
                        ForEach(items) { card in
                            row(card)
                        }
                    } header: {
                        Text(group.title)
                            .font(Typo.caption)
                            .foregroundStyle(Palette.textTertiary)
                            .textCase(.uppercase)
                            .tracking(0.6)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(Metrics.space3)
    }

    private var categoryPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Metrics.space2) {
                FilterChip(title: "全部", isSelected: category == nil, accent: accent) {
                    category = nil
                }
                ForEach(store.categories, id: \.self) { name in
                    FilterChip(title: name, isSelected: category == name, accent: accent) {
                        category = category == name ? nil : name
                    }
                }
            }
        }
    }

    private func row(_ card: ConnectorCard) -> some View {
        NavigationLink {
            ConnectorDetailView(card: card, store: store)
        } label: {
            ConnectorRowView(card: card, isBusy: store.busyIDs.contains(card.id))
        }
        .buttonStyle(.plain)
        .listRowInsets(
            EdgeInsets(
                top: Metrics.space2,
                leading: Metrics.gutter,
                bottom: Metrics.space2,
                trailing: Metrics.gutter
            )
        )
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if card.residency == .local {
                Button(role: .destructive) {
                    actionTarget = card
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .tint(Palette.danger)
            } else {
                Button(role: .destructive) {
                    actionTarget = card
                } label: {
                    Label("更多", systemImage: "ellipsis.circle")
                }
                .tint(Palette.danger)
            }
        }
        .contextMenu {
            Button {
                actionTarget = card
            } label: {
                Label("連線動作", systemImage: "bolt.horizontal.circle")
            }
            if let verb = card.verb {
                Button {
                    Task { await store.runVerb(card) }
                } label: {
                    Label(verb.label, systemImage: verb.systemImage)
                }
            }
            if card.residency == .local {
                Button {
                    Task { await store.setLocalEnabled(card, enabled: !card.isEnabled) }
                } label: {
                    Label(card.isEnabled ? "關閉" : "開啟", systemImage: "power")
                }
            }
        }
    }

    private var emptyState: some View {
        Group {
            if query.isEmpty && category == nil {
                EmptyStateView(
                    systemImage: "app.connected.to.app.below.fill",
                    title: "尚無連接器",
                    message: "這個 gateway 還沒有連接任何應用程式。你可以自行加入一個 MCP 伺服器。",
                    actionTitle: "加入伺服器",
                    action: { showAddServer = true }
                )
            } else {
                EmptyStateView(
                    systemImage: "magnifyingglass",
                    title: "找不到符合的連接器",
                    message: "試試其他關鍵字，或清除分類篩選。",
                    actionTitle: "清除篩選",
                    action: {
                        query = ""
                        category = nil
                    }
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showAddServer = true
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("加入伺服器")
        }
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice = store.notice {
            InlineBanner(kind: .success, title: notice)
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, Metrics.space2)
        }
    }

    // MARK: - Data

    private var filtered: [ConnectorCard] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.cards.filter { card in
            if let category, card.category != category { return false }
            guard !trimmed.isEmpty else { return true }
            return card.name.localizedCaseInsensitiveContains(trimmed)
                || card.slug.localizedCaseInsensitiveContains(trimmed)
                || card.details?.localizedCaseInsensitiveContains(trimmed) == true
        }
    }

    private var authSheet: Binding<MarketplaceWebSheet?> {
        Binding(
            get: { store.pendingAuthURL.map { MarketplaceWebSheet(url: $0) } },
            set: { if $0 == nil { store.pendingAuthURL = nil } }
        )
    }
}

// MARK: - Row

/// One connector row: the kind, the state and the one fact line the desktop
/// prints under the name.
struct ConnectorRowView: View {
    var card: ConnectorCard
    var isBusy: Bool

    var body: some View {
        HStack(spacing: 12) {
            IconTile(systemImage: iconName, colors: [card.state.tint, card.state.tint.opacity(0.6)], size: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(card.name)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                    if isBusy {
                        ProgressView().controlSize(.mini)
                    }
                }
                HStack(spacing: 6) {
                    Text(card.kind.label)
                    Text("·")
                    Text(card.state.label)
                    if let fact = card.fact {
                        Text("·")
                        Text(fact)
                    }
                }
                .font(Typo.meta)
                .foregroundStyle(Palette.textTertiary)
                .lineLimit(1)
            }

            Spacer(minLength: 6)

            if let verb = card.verb {
                TagPill(text: verb.label, systemImage: verb.systemImage, tint: card.state.tint)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private var iconName: String {
        switch card.kind {
        case .managed: return "app.connected.to.app.below.fill"
        case .mcpCustom: return "cube.transparent"
        case .mcpPlugin: return "puzzlepiece.extension.fill"
        }
    }
}

// MARK: - Auth sheet

/// A web page the phone opens in a sheet.
struct MarketplaceWebSheet: Identifiable {
    var url: URL
    var id: String { url.absoluteString }
}
