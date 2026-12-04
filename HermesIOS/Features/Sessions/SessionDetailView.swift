import SwiftUI

/// A conversation's metadata and everything you can do to it.
///
/// The desktop spreads this across a details popover and a kebab menu. A phone
/// gives it a screen: the facts read top to bottom, the actions live in a
/// bar along the bottom edge where the thumb already is.
struct SessionDetailView: View {

    let sessionID: String

    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var local = SessionsStore()
    @State private var fetched: SessionInfo?
    @State private var titleDraft = ""
    @State private var isLoading = false
    @State private var showDeleteConfirm = false
    @State private var showItems = false
    @State private var shareURL: URL?
    @State private var showShare = false
    @State private var notice: String?

    @FocusState private var titleFocused: Bool

    private var accent: Color { settings.accent.fill }

    /// The session this screen describes: the store's copy when the list
    /// already holds it, otherwise the one fetched on appear.
    private var session: SessionInfo? {
        store.sessions.first(where: { $0.id == sessionID }) ?? fetched
    }

    init(sessionID: String) {
        self.sessionID = sessionID
    }

    init(session: SessionInfo) {
        self.sessionID = session.id
    }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            if let session {
                detail(session)
            } else if isLoading {
                ProgressView("正在載入對話…")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
            } else {
                EmptyStateView(
                    systemImage: "questionmark.circle",
                    title: "找不到這場對話",
                    message: "它可能已被刪除，或不屬於目前的連線。"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("對話資訊")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog(
            "刪除這場對話？",
            isPresented: $showDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("刪除", role: .destructive) { Task { await delete() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("刪除後無法復原，連同它的訊息紀錄一起移除。")
        }
        .sheet(isPresented: $showItems) {
            NavigationStack { ChatItemsView() }
        }
        .sheet(isPresented: $showShare) {
            SessionShareSheet(items: shareURL.map { [$0] as [Any] } ?? [])
        }
        .overlay(alignment: .top) { noticeBanner }
    }

    // MARK: - Detail

    private func detail(_ session: SessionInfo) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                titleBlock(session)
                statusBlock(session)
                workBlock(session)
                timeBlock(session)
                originBlock(session)
                itemsLink
            }
            .padding(Metrics.space4)
        }
        .safeAreaInset(edge: .bottom) { actionBar(session) }
    }

    private func titleBlock(_ session: SessionInfo) -> some View {
        SurfaceCard(elevated: false) {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                Text("對話名稱")
                    .sectionLabel()

                TextField("對話名稱", text: $titleDraft)
                    .font(Typo.displaySM)
                    .foregroundStyle(Palette.textPrimary)
                    .textFieldStyle(.plain)
                    .submitLabel(.done)
                    .focused($titleFocused)
                    .onSubmit { commitTitle(session) }
                    .onChange(of: titleFocused) { _, focused in
                        if !focused { commitTitle(session) }
                    }

                Text(session.id)
                    .font(Typo.monoSmall)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private func statusBlock(_ session: SessionInfo) -> some View {
        let status = SessionStatus(session: session, failureStreak: local.failureStreak(for: session))
        return HStack(spacing: Metrics.space2) {
            TagPill(text: status.label, systemImage: "circle.fill", tint: status.tint)
            if session.pinned == true {
                TagPill(text: "已置頂", systemImage: "pin.fill", tint: Palette.textSecondary)
            }
            if session.unread == true {
                TagPill(text: "未讀", systemImage: "circle.fill", tint: accent)
            }
            if session.archived == true {
                TagPill(text: "已封存", systemImage: "archivebox.fill", tint: Palette.textSecondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func workBlock(_ session: SessionInfo) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            SectionHeader("工作內容")

            SurfaceCard(elevated: false) {
                VStack(alignment: .leading, spacing: Metrics.space3) {
                    DetailValueRow(
                        key: "工作目錄",
                        value: session.cwd ?? "—",
                        mono: true
                    )

                    DetailValueRow(
                        key: "Git 分支",
                        value: session.gitBranch ?? "—",
                        mono: true
                    )

                    KeyValueRow(
                        key: "模型",
                        value: session.model ?? "—"
                    )

                    KeyValueRow(
                        key: "供應商",
                        value: session.provider ?? "—"
                    )

                    KeyValueRow(
                        key: "訊息數",
                        value: session.messageCount.map(String.init) ?? "—"
                    )

                    KeyValueRow(
                        key: "工具呼叫",
                        value: session.toolCallCount.map(String.init) ?? "—"
                    )
                }
            }
        }
    }

    private func timeBlock(_ session: SessionInfo) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            SectionHeader("用量")

            SurfaceCard(elevated: false) {
                VStack(alignment: .leading, spacing: Metrics.space3) {
                    KeyValueRow(
                        key: "輸入 Token",
                        value: SessionFormat.tokens(session.inputTokens ?? 0)
                    )
                    KeyValueRow(
                        key: "輸出 Token",
                        value: SessionFormat.tokens(session.outputTokens ?? 0)
                    )
                    KeyValueRow(
                        key: "Token 合計",
                        value: SessionFormat.tokens(session.totalTokens)
                    )
                    KeyValueRow(
                        key: "花費",
                        value: SessionFormat.cost(session.cost),
                        tint: session.cost > 0 ? Palette.textPrimary : Palette.textTertiary
                    )
                }
            }
        }
    }

    private func originBlock(_ session: SessionInfo) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            SectionHeader("來源")

            SurfaceCard(elevated: false) {
                VStack(alignment: .leading, spacing: Metrics.space3) {
                    KeyValueRow(
                        key: "代理",
                        value: profileName(for: session)
                    )
                    KeyValueRow(
                        key: "連線",
                        value: session.connectionID ?? "本機"
                    )
                    KeyValueRow(
                        key: "來源",
                        value: session.source ?? "—"
                    )

                    DetailValueRow(
                        key: "建立時間",
                        value: SessionClock.stamp(session.startedAt)
                    )
                    DetailValueRow(
                        key: "最後活動",
                        value: SessionClock.stamp(session.lastActive)
                    )
                    if let endedAt = session.endedAt {
                        DetailValueRow(
                            key: "結束時間",
                            value: SessionClock.stamp(endedAt)
                        )
                    }

                    Button {
                        SessionClipboard.copy(session.id)
                        flash("已複製對話 ID")
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11, weight: .semibold))
                            Text("複製對話 ID")
                                .font(Typo.ui)
                        }
                        .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var itemsLink: some View {
        Button {
            showItems = true
        } label: {
            HStack(spacing: 10) {
                IconTile(systemImage: "square.grid.2x2", colors: [accent, accent.opacity(0.6)], size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text("對話詳細內容")
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    Text("例程、素材、檔案與網頁")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.textTertiary)
            }
            .padding(.vertical, Metrics.space2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func actionBar(_ session: SessionInfo) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Metrics.space2) {
                actionButton("重新命名", systemImage: "pencil") {
                    titleFocused = true
                }
                actionButton(session.pinned == true ? "取消置頂" : "置頂", systemImage: "pin") {
                    Task { await store.setPinned(session, pinned: !(session.pinned == true)) }
                }
                actionButton("封存", systemImage: "archivebox") {
                    Task {
                        await store.setArchived(session, archived: true)
                        dismiss()
                    }
                }
                actionButton("匯出", systemImage: "square.and.arrow.up") {
                    Task {
                        if let url = await local.export(session) {
                            shareURL = url
                            showShare = true
                        }
                    }
                }
                actionButton("刪除", systemImage: "trash", destructive: true) {
                    showDeleteConfirm = true
                }
            }
            .padding(.horizontal, Metrics.space4)
            .padding(.vertical, Metrics.space2)
        }
        .background(.bar)
    }

    private func actionButton(
        _ title: String,
        systemImage: String,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let tint = destructive ? Palette.danger : Palette.textPrimary
        return Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(Typo.ui)
                    .fontWeight(.medium)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .fill(tint.opacity(0.08))
            }
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .strokeBorder(tint.opacity(0.20), lineWidth: Metrics.hairline)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var noticeBanner: some View {
        if let notice {
            InlineBanner(kind: .success, title: notice)
                .padding(.horizontal, Metrics.space4)
                .padding(.top, Metrics.space2)
                .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    // MARK: - Data

    private func load() async {
        if let session = store.sessions.first(where: { $0.id == sessionID }) {
            titleDraft = session.displayTitle
            return
        }
        isLoading = true
        defer { isLoading = false }
        await local.configure(with: settings)
        guard let detail = try? await local.session(id: sessionID) else { return }
        fetched = detail
        titleDraft = detail.displayTitle
    }

    private func commitTitle(_ session: SessionInfo) {
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != session.displayTitle else { return }
        Task {
            if await local.rename(session, to: trimmed) {
                await store.loadSessions()
            }
        }
    }

    private func delete() async {
        guard let session = store.sessions.first(where: { $0.id == sessionID }) ?? fetched else { return }
        await store.deleteSession(session)
        dismiss()
    }

    private func profileName(for session: SessionInfo) -> String {
        guard let profile = session.profile, !profile.isEmpty else { return "預設" }
        return store.profiles.first { $0.name == profile }?.title ?? profile
    }

    private func flash(_ message: String) {
        notice = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            if notice == message { notice = nil }
        }
    }
}

// MARK: - Detail row

/// A value that needs the full width — a path, a timestamp, an identifier.
private struct DetailValueRow: View {
    let key: String
    let value: String
    var mono: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(key)
                .font(Typo.ui)
                .foregroundStyle(Palette.textSecondary)
            Text(value)
                .font(mono ? Typo.mono : Typo.ui)
                .fontWeight(.medium)
                .foregroundStyle(Palette.textPrimary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
