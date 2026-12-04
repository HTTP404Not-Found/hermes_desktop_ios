import SwiftUI

/// The skills and plugins catalogue.
///
/// The desktop lays the catalogue out as shelves with a filter sidebar; a
/// phone puts the filters in a sheet, keeps the featured picks in a carousel
/// at the top, and grows the list as the reader scrolls.
struct CatalogView: View {

    @Environment(AppSettings.self) private var settings

    @State private var store = CatalogStore()
    @State private var showFilters = false
    @State private var pendingKind: CatalogKind?
    @State private var visibleLimit = 40
    @State private var query = ""

    private var accent: Color { settings.accent.fill }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()
            content
        }
        .navigationTitle("技能市集")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜尋技能或外掛")
        .onChange(of: query) { _, new in
            store.query = new
            visibleLimit = 40
        }
        .toolbar { toolbar }
        .task { await store.load(settings) }
        .refreshable { await store.reload(settings) }
        .sheet(isPresented: $showFilters) {
            CatalogFilterSheet(store: store, resultCount: store.filtered.count)
                .presentationDetents([.medium, .large])
        }
        .confirmationDialog(
            "切換到技能目錄？",
            isPresented: kindBinding,
            titleVisibility: .visible
        ) {
            Button("下載技能目錄") {
                guard let kind = pendingKind else { return }
                pendingKind = nil
                visibleLimit = 40
                Task { await store.load(settings, kind: kind) }
            }
            Button("取消", role: .cancel) { pendingKind = nil }
        } message: {
            Text("技能目錄比外掛目錄大很多（約 \(CatalogKind.skills.downloadHint)），第一次切換需要下載。")
        }
        .overlay(alignment: .top) { noticeBanner }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if store.isLoading && store.entries.isEmpty {
            ProgressView("正在載入目錄…")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = store.errorMessage, store.entries.isEmpty {
            VStack(spacing: Metrics.space4) {
                InlineBanner(kind: .error, title: "讀不到目錄", message: error)
                SecondaryButton(title: "再試一次", systemImage: "arrow.clockwise") {
                    Task { await store.reload(settings) }
                }
                .padding(.horizontal, Metrics.gutter)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if store.filtered.isEmpty {
            emptyState
        } else {
            catalogueList
        }
    }

    private var catalogueList: some View {
        List {
            if !store.featured.isEmpty, query.isEmpty {
                Section {
                    featuredCarousel
                        .listRowInsets(EdgeInsets(top: Metrics.space2, leading: 0, bottom: Metrics.space2, trailing: 0))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            Section {
                ForEach(visible) { entry in
                    row(entry)
                    if entry.id == visible.last?.id {
                        Color.clear
                            .frame(height: 1)
                            .onAppear {
                                if visibleLimit < store.filtered.count {
                                    visibleLimit += 40
                                }
                            }
                    }
                }
            } header: {
                HStack {
                    Text(resultTitle)
                    Spacer()
                    Text("\(store.filtered.count)")
                        .monospacedDigit()
                }
                .font(Typo.caption)
                .foregroundStyle(Palette.textTertiary)
                .textCase(.uppercase)
                .tracking(0.6)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(Metrics.space3)
    }

    private var featuredCarousel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Metrics.space3) {
                ForEach(store.featured) { entry in
                    NavigationLink {
                        CatalogEntryView(entry: entry, store: store)
                    } label: {
                        CatalogFeaturedCard(entry: entry)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, Metrics.gutter)
        }
    }

    private func row(_ entry: CatalogEntry) -> some View {
        NavigationLink {
            CatalogEntryView(entry: entry, store: store)
        } label: {
            CatalogRowView(entry: entry, store: store)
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
    }

    private var emptyState: some View {
        Group {
            if query.isEmpty && store.facets.isEmpty {
                EmptyStateView(
                    systemImage: "storefront.fill",
                    title: "目錄是空的",
                    message: "這個目錄沒有任何項目。",
                    actionTitle: "重新載入",
                    action: { Task { await store.reload(settings) } }
                )
            } else {
                EmptyStateView(
                    systemImage: "magnifyingglass",
                    title: "找不到符合的項目",
                    message: "試試其他關鍵字，或清除篩選條件。",
                    actionTitle: "清除篩選",
                    action: {
                        store.facets = CatalogFacets()
                        query = ""
                        store.query = ""
                        visibleLimit = 40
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
            Menu {
                Picker("目錄", selection: kindSelection) {
                    ForEach(CatalogKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                Divider()
                Picker("排序", selection: $store.sort) {
                    ForEach(CatalogSort.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                Divider()
                if store.kind == .skills {
                    Button {
                        Task { await store.updateAllSkills() }
                    } label: {
                        Label("更新技能", systemImage: "arrow.down.circle")
                    }
                }
                Button {
                    Task { await store.reload(settings) }
                } label: {
                    Label("重新整理", systemImage: "arrow.clockwise")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("更多動作")
        }

        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showFilters = true
            } label: {
                Image(systemName: store.facets.isEmpty ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
            .accessibilityLabel("篩選")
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

    private var visible: [CatalogEntry] {
        Array(store.filtered.prefix(visibleLimit))
    }

    private var resultTitle: String {
        store.facets.isEmpty ? "全部\(store.kind.title)" : "篩選結果"
    }

    private var kindSelection: Binding<CatalogKind> {
        Binding(
            get: { store.kind },
            set: { next in
                guard next != store.kind else { return }
                pendingKind = next
            }
        )
    }

    private var kindBinding: Binding<Bool> {
        Binding(
            get: { pendingKind != nil },
            set: { if !$0 { pendingKind = nil } }
        )
    }
}

// MARK: - Cards

/// One catalogue row.
struct CatalogRowView: View {
    var entry: CatalogEntry
    var store: CatalogStore

    var body: some View {
        HStack(spacing: 12) {
            CatalogIcon(entry: entry, size: 40)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.displayName)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)

                if !entry.details.isEmpty {
                    Text(entry.details)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    TagPill(text: entry.displayCategory, tint: Palette.textSecondary)
                    if !entry.tierLabel.isEmpty {
                        TagPill(text: entry.tierLabel, tint: Primitive.blue)
                    }
                    if let stars = entry.stars, stars > 0 {
                        TagPill(text: "\(stars)", systemImage: "star.fill", tint: Palette.badgeAmber)
                    }
                }
            }

            Spacer(minLength: 6)

            if store.isInstalled(entry) {
                TagPill(text: "已安裝", systemImage: "checkmark.circle.fill", tint: Palette.badgeGreen)
            } else if store.hasUpdate(entry) {
                TagPill(text: "可更新", systemImage: "arrow.down.circle", tint: Primitive.orangeDeep)
            }
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

/// The carousel card.
struct CatalogFeaturedCard: View {
    var entry: CatalogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            CatalogIcon(entry: entry, size: 56)
            Text(entry.displayName)
                .font(Typo.ui).fontWeight(.semibold)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(entry.displayCategory)
                .font(Typo.meta)
                .foregroundStyle(Palette.textTertiary)
        }
        .frame(width: 140, alignment: .leading)
        .padding(Metrics.space3)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                .fill(Palette.elevated)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
    }
}

/// The catalogue's mark. The feed carries artwork for a few entries only, so
/// the rest fall back to the kind's own glyph.
struct CatalogIcon: View {
    var entry: CatalogEntry
    var size: CGFloat

    var body: some View {
        Group {
            if let url = URL(string: entry.imageURL), !entry.imageURL.isEmpty {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFill()
                    case .failure:
                        fallback
                    case .empty:
                        ProgressView().controlSize(.small)
                    @unknown default:
                        fallback
                    }
                }
            } else {
                fallback
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous))
    }

    private var fallback: some View {
        ZStack {
            Rectangle()
                .fill(LinearGradient(
                    colors: [Primitive.blue.opacity(0.85), Primitive.violet.opacity(0.75)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ))
            Image(systemName: entry.kind.systemImage)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(.white)
        }
    }
}
