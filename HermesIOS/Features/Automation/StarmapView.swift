import SwiftUI

/// The memory graph.
///
/// The desktop draws a force-directed graph on a canvas; a phone cannot make
/// that readable, so the graph becomes a clustered list with a small overview
/// drawn on a canvas, and each node opens into the full text of what the
/// agent wrote down.
struct StarmapView: View {

    @Environment(AppSettings.self) private var settings

    @State private var store = StarmapStore()
    @State private var query = ""
    @State private var selectedNode: AutoStarmapNode?
    @State private var notice: String?

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()
            content
        }
        .navigationTitle("記憶圖譜")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜尋記憶")
        .refreshable { await store.load() }
        .task {
            await store.configure(with: settings)
            await store.load()
        }
        .sheet(item: $selectedNode) { node in
            StarmapNodeDetailView(node: node, store: store)
        }
        .overlay(alignment: .top) { noticeBanner }
        .onChange(of: store.notice) { _, value in
            guard let value else { return }
            store.clearNotice()
            flash(value)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        AutoPlaceholder(
            isLoading: store.isLoading,
            isEmpty: (store.graph?.nodes.isEmpty ?? true) && (store.graph?.cards.isEmpty ?? true),
            errorMessage: store.errorMessage,
            emptySystemImage: "point.3.connected.trianglepath.dotted",
            emptyTitle: "還沒有記憶圖譜",
            emptyMessage: "代理學到的技能與記憶會出現在這裡。",
            onRetry: { Task { await store.load() } }
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.space4) {
                    overview
                    clusterList
                    if !cards.isEmpty {
                        cardList
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.bottom, Metrics.space8)
            }
        }
    }

    // MARK: - Overview

    /// The graph as one picture: a bubble per category, sized by how much the
    /// agent learned in it.
    private var overview: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader(
                    "全貌",
                    subtitle: clusters.isEmpty ? nil : "\(nodeCount) 個節點 · \(edgeCount) 條關聯"
                )

                Canvas { context, size in
                    guard !clusters.isEmpty else { return }
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    let radius = min(size.width, size.height) / 2 - 34
                    let largest = max(1, clusters.map(\.count).max() ?? 1)

                    for (index, cluster) in clusters.enumerated() {
                        let angle = (2 * Double.pi / Double(max(1, clusters.count))) * Double(index)
                        let point = CGPoint(
                            x: center.x + radius * CGFloat(cos(angle)),
                            y: center.y + radius * CGFloat(sin(angle))
                        )
                        let bubble = 20 + 26 * (CGFloat(cluster.count) / CGFloat(largest))

                        let rect = CGRect(
                            x: point.x - bubble / 2,
                            y: point.y - bubble / 2,
                            width: bubble,
                            height: bubble
                        )
                        context.fill(
                            Path(ellipseIn: rect),
                            with: .color(Primitive.blue.opacity(0.22))
                        )
                        context.stroke(
                            Path(ellipseIn: rect),
                            with: .color(Primitive.blue.opacity(0.55)),
                            lineWidth: 1
                        )

                        var text = context.resolve(Text(cluster.category).font(Typo.micro))
                        text.shading = .color(Palette.textSecondary)
                        context.draw(
                            text,
                            at: CGPoint(x: point.x, y: point.y + bubble / 2 + 9)
                        )
                    }
                }
                .frame(height: 200)
            }
        }
    }

    // MARK: - Clusters

    private var clusterList: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            ForEach(groups) { group in
                SurfaceCard {
                    VStack(alignment: .leading, spacing: Metrics.space2) {
                        SectionHeader(group.category, subtitle: "\(group.nodes.count) 個節點")

                        ForEach(group.nodes) { node in
                            Button {
                                selectedNode = node
                            } label: {
                                StarmapNodeRow(node: node)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Cards

    private var cardList: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            SectionHeader("自由記憶", subtitle: "不是圖譜節點的片段")
            ForEach(cards) { card in
                SurfaceCard {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(card.title.isEmpty ? card.sourceLabel : card.title)
                                .font(Typo.body.weight(.semibold))
                                .foregroundStyle(Palette.textPrimary)
                            Spacer(minLength: 4)
                            Text(AutoClock.age(for: card.timestamp))
                                .font(Typo.micro)
                                .foregroundStyle(Palette.textTertiary)
                        }
                        if !card.body.isEmpty {
                            Text(card.body)
                                .font(Typo.callout)
                                .foregroundStyle(Palette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Data

    private var clusters: [AutoStarmapCluster] {
        store.graph?.clusters ?? []
    }

    private var nodeCount: Int {
        store.graph?.nodes.count ?? 0
    }

    private var edgeCount: Int {
        store.graph?.edges.count ?? 0
    }

    private var cards: [AutoStarmapCard] {
        store.graph?.cards ?? []
    }

    private var groups: [AutoStarmapClusterGroup] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let nodes = (store.graph?.nodes ?? []).filter { node in
            guard !trimmed.isEmpty else { return true }
            return node.label.lowercased().contains(trimmed)
                || node.category.lowercased().contains(trimmed)
        }
        var buckets: [String: [AutoStarmapNode]] = [:]
        for node in nodes {
            buckets[node.category.isEmpty ? "其他" : node.category, default: []].append(node)
        }
        return buckets
            .map { AutoStarmapClusterGroup(category: $0.key, nodes: $0.value) }
            .sorted { $0.category < $1.category }
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice {
            InlineBanner(kind: .success, title: notice)
                .padding(.horizontal, Metrics.space4)
                .padding(.top, Metrics.space2)
        }
    }

    /// Shows the outcome of an action for a moment, then lets it go.
    private func flash(_ message: String) {
        notice = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if notice == message { notice = nil }
        }
    }
}

/// The nodes of one category.
struct AutoStarmapClusterGroup: Identifiable {
    var category: String
    var nodes: [AutoStarmapNode]

    var id: String { category }
}

// MARK: - Node row

/// One node in the clustered list.
struct StarmapNodeRow: View {
    var node: AutoStarmapNode

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: node.kind == "skill" ? "wand.and.stars" : "brain.head.profile")
                .font(.system(size: 13))
                .foregroundStyle(node.kind == "skill" ? Primitive.violet : Primitive.blue)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(node.label)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                    .lineLimit(2)
                HStack(spacing: 6) {
                    Text(node.kindLabel)
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                    if node.useCount > 0 {
                        Text("用過 \(node.useCount) 次")
                            .font(Typo.micro)
                            .foregroundStyle(Palette.textTertiary)
                    }
                    if node.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            }

            Spacer(minLength: 0)

            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.textTertiary)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

// MARK: - Node detail

/// The full text of one memory, and the place to rewrite it.
struct StarmapNodeDetailView: View {

    let node: AutoStarmapNode
    let store: StarmapStore

    @Environment(\.dismiss) private var dismiss

    @State private var content = ""
    @State private var isSaving = false

    var body: some View {
        NavigationStack {
            Group {
                if store.isLoadingNode {
                    ProgressView("正在讀取…")
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = store.nodeError {
                    VStack(spacing: 14) {
                        InlineBanner(kind: .error, title: "讀取失敗", message: error)
                        SecondaryButton(title: "再試一次", systemImage: "arrow.clockwise") {
                            Task { await store.openNodeDetail(id: node.id) }
                        }
                    }
                    .padding(.horizontal, Metrics.gutter)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    editor
                }
            }
            .navigationTitle(node.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("儲存") { save() }
                        .fontWeight(.semibold)
                        .disabled(isSaving || content.isEmpty)
                }
            }
            .task {
                await store.openNodeDetail(id: node.id)
                content = store.openNode?.content ?? ""
            }
        }
    }

    private var editor: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader(
                    node.kindLabel,
                    subtitle: node.category.isEmpty ? nil : node.category
                )

                TextEditor(text: $content)
                    .font(Typo.field)
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 320)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .fill(Palette.sunken)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
                    }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, Metrics.space8)
        }
    }

    private func save() {
        isSaving = true
        Task {
            let ok = await store.saveNode(id: node.id, content: content)
            isSaving = false
            if ok { dismiss() }
        }
    }
}
