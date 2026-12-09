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
    /// Whether the screen browses the published catalogue or the live hub.
    @State private var mode: CatalogBrowseMode = .catalogue
    /// The hub result whose detail is open.
    @State private var detailResult: SkillHubResult?

    private var accent: Color { settings.accent.fill }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()
            content
        }
        .navigationTitle("技能市集")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: Text(searchPrompt))
        .onSubmit(of: .search) { submitSearch() }
        .onChange(of: query) { _, new in
            // The catalogue's own filter answers every keystroke; the hub's
            // search only answers a deliberate ask.
            guard mode == .catalogue else { return }
            store.query = new
            visibleLimit = 40
        }
        .onChange(of: mode) { _, next in
            // The two faces share one field, so the filter follows the
            // field when the reader comes back to the catalogue.
            if next == .catalogue {
                store.query = query
                visibleLimit = 40
            }
        }
        .onChange(of: store.hubSupport) { _, support in
            // A gateway without the hub leaves nothing to browse there, so
            // the reader goes back to the published catalogue.
            if support == .unsupported, mode == .hub {
                mode = .catalogue
            }
        }
        .toolbar { toolbar }
        .task {
            async let probe: Void = store.probeHubSupport(settings)
            await store.load(settings)
            await probe
        }
        .refreshable { await store.reload(settings) }
        .sheet(isPresented: $showFilters) {
            CatalogFilterSheet(store: store, resultCount: store.filtered.count)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $detailResult) { result in
            SkillHubDetailSheet(result: result, store: store)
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
        } else if mode == .hub, store.hubSupport != .unsupported {
            hubList
        } else if store.filtered.isEmpty {
            emptyState
        } else {
            catalogueList
        }
    }

    /// The live hub: the sources the gateway is connected to, the search
    /// field, and the results.
    ///
    /// The hub is a separate face of the market, not another catalogue
    /// shelf — its rows install by identifier, so they carry their own
    /// actions.
    private var hubList: some View {
        List {
            Section {
                hubModePicker
                    .listRowInsets(EdgeInsets(top: Metrics.space2, leading: Metrics.gutter, bottom: Metrics.space2, trailing: Metrics.gutter))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            Section {
                hubSearchControls
                    .listRowInsets(EdgeInsets(top: Metrics.space2, leading: Metrics.gutter, bottom: Metrics.space2, trailing: Metrics.gutter))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if !store.hubSources.isEmpty {
                Section {
                    SkillHubSourcesRow(sources: store.hubSources)
                        .listRowInsets(EdgeInsets(top: Metrics.space2, leading: Metrics.gutter, bottom: Metrics.space2, trailing: Metrics.gutter))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            if let error = store.hubErrorMessage {
                Section {
                    InlineBanner(kind: .error, title: "技能市集搜尋失敗", message: error)
                        .listRowInsets(EdgeInsets(top: Metrics.space2, leading: Metrics.gutter, bottom: Metrics.space2, trailing: Metrics.gutter))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            if store.isSearchingHub {
                Section {
                    ProgressView("正在搜尋技能市集…")
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .listRowInsets(EdgeInsets(top: Metrics.space2, leading: Metrics.gutter, bottom: Metrics.space2, trailing: Metrics.gutter))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            } else if store.hasSearchedHub {
                Section {
                    SkillHubSearchMeta(
                        count: store.hubResults.count,
                        milliseconds: store.hubSearchMilliseconds,
                        sourceCounts: store.hubSourceCounts,
                        timedOut: store.hubTimedOut
                    )
                    .listRowInsets(EdgeInsets(top: Metrics.space2, leading: Metrics.gutter, bottom: Metrics.space2, trailing: Metrics.gutter))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                }
            } else if !store.hubFeatured.isEmpty || !store.officialSkills.isEmpty {
                hubLanding
            }

            if store.hasSearchedHub {
                Section {
                    if store.hubResults.isEmpty {
                        EmptyStateView(
                            systemImage: "magnifyingglass",
                            title: "找不到符合的技能",
                            message: "試試其他關鍵字。",
                            actionTitle: nil,
                            action: nil
                        )
                        .listRowInsets(EdgeInsets(top: 0, leading: Metrics.gutter, bottom: 0, trailing: Metrics.gutter))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    } else {
                        ForEach(store.hubResults) { result in
                            SkillHubResultRow(result: result, store: store) {
                                detailResult = result
                            }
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
                    }
                } header: {
                    Text("搜尋結果")
                        .font(Typo.caption)
                        .foregroundStyle(Palette.textTertiary)
                        .textCase(.uppercase)
                        .tracking(0.6)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(Metrics.space3)
    }

    /// The hub's landing state: the index's featured skills and the
    /// optional skills that ship with Hermes.
    ///
    /// The desktop shows the same before the reader searches, so the tab
    /// proves itself the moment it is opened.
    private var hubLanding: some View {
        VStack(alignment: .leading, spacing: Metrics.space4) {
            if !store.hubFeatured.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    SectionHeader(
                        "精選技能",
                        subtitle: store.hubIndexAvailable
                            ? "來自 Hermes 索引 — 搜尋可以找到更多"
                            : "來自已連接的來源"
                    )
                    ForEach(store.hubFeatured) { result in
                        SkillHubResultRow(result: result, store: store) {
                            detailResult = result
                        }
                    }
                }
            }

            if !store.officialSkills.isEmpty {
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    SectionHeader("官方選配技能")
                    ForEach(store.officialSkills) { skill in
                        SkillHubOfficialRow(skill: skill, store: store) {
                            detailResult = SkillHubResult(
                                name: skill.name,
                                description: skill.description,
                                source: "official",
                                identifier: skill.identifier,
                                trustLevel: "builtin",
                                repo: nil,
                                tags: skill.tags
                            )
                        }
                    }
                }
            }
        }
    }

    /// The switch between the published catalogue and the live hub.
    ///
    /// It is hidden on a gateway that does not serve the hub at all — the
    /// catalogue is still perfectly usable there.
    @ViewBuilder
    private var hubModePicker: some View {
        if store.hubSupport != .unsupported {
            Picker("瀏覽模式", selection: $mode) {
                ForEach(CatalogBrowseMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    /// The hub's search controls.
    ///
    /// The hub is asked for results on a deliberate ask — the return key in
    /// the search field or this button — not on every keystroke, the way the
    /// catalogue's own filter works.
    private var hubSearchControls: some View {
        HStack(spacing: Metrics.space2) {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("輸入關鍵字後按搜尋")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(query)
                    .font(Typo.ui)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            SecondaryButton(title: "搜尋", systemImage: "magnifyingglass") {
                submitSearch()
            }
            .frame(width: 96)
        }
    }

    /// Run the hub search. The catalogue's own text is never sent to the hub
    /// by accident.
    private func submitSearch() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard mode == .hub, !trimmed.isEmpty else { return }
        Task { await store.searchHub(query: trimmed) }
    }

    private var searchPrompt: String {
        mode == .hub ? "在技能市集搜尋（GitHub、官方、社群）…" : "搜尋技能或外掛"
    }

    private var catalogueList: some View {
        List {
            if let notice = store.hubUnsupportedNotice {
                Section {
                    InlineBanner(kind: .info, title: notice)
                        .listRowInsets(EdgeInsets(top: Metrics.space2, leading: Metrics.gutter, bottom: Metrics.space2, trailing: Metrics.gutter))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
            }

            Section {
                hubModePicker
                    .listRowInsets(EdgeInsets(top: Metrics.space2, leading: Metrics.gutter, bottom: Metrics.space2, trailing: Metrics.gutter))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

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
