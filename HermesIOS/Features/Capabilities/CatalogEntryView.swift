import SwiftUI

/// One catalogue entry in full.
///
/// The desktop opens the entry in a dialog with its install button in the
/// footer; a phone pushes it and keeps the install button anchored to the
/// bottom, where the thumb already is.
struct CatalogEntryView: View {

    var entry: CatalogEntry
    var store: CatalogStore

    @State private var showUninstallConfirm = false

    private var isInstalled: Bool { store.isInstalled(entry) }
    private var hasUpdate: Bool { store.hasUpdate(entry) }
    private var isBusy: Bool { store.busyIDs.contains(entry.id) }

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.space4) {
                    header
                    if !entry.overview.isEmpty {
                        Text(entry.overview)
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !entry.details.isEmpty {
                        Text(entry.details)
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    facts
                    if !entry.tags.isEmpty {
                        tagSection
                    }
                    if !entry.tools.isEmpty {
                        listSection(title: "提供的工具", rows: entry.tools)
                    }
                    if !entry.commands.isEmpty {
                        listSection(title: "指令", rows: entry.commands)
                    }
                    if !entry.requirements.isEmpty {
                        listSection(title: "需要的環境變數", rows: entry.requirements)
                    }
                    if !entry.platforms.isEmpty {
                        listSection(title: "支援的平台", rows: entry.platforms)
                    }
                    if let hubIdentifier = entry.hubIdentifier, store.hubSupport == .available {
                        hubSection(identifier: hubIdentifier)
                    }
                }
                .padding(Metrics.gutter)
            }
        }
        .navigationTitle(entry.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { actionBar }
        .confirmationDialog(
            "移除這個技能？",
            isPresented: $showUninstallConfirm,
            titleVisibility: .visible
        ) {
            Button("移除", role: .destructive) {
                Task { await store.uninstall(entry) }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("技能會從這台機器上移除，之後可以從市集重新安裝。")
        }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(alignment: .top, spacing: Metrics.space3) {
            CatalogIcon(entry: entry, size: 64)

            VStack(alignment: .leading, spacing: Metrics.space2) {
                Text(entry.displayName)
                    .font(Typo.displaySM)
                    .foregroundStyle(Palette.textPrimary)

                HStack(spacing: 6) {
                    TagPill(text: entry.displayCategory, tint: Palette.textSecondary)
                    if !entry.tierLabel.isEmpty {
                        TagPill(text: entry.tierLabel, tint: Primitive.blue)
                    }
                    if !entry.version.isEmpty {
                        TagPill(text: entry.version, tint: Palette.textTertiary)
                    }
                }

                if isInstalled {
                    TagPill(text: "已安裝", systemImage: "checkmark.circle.fill", tint: Palette.badgeGreen)
                } else if hasUpdate {
                    TagPill(text: "可更新", systemImage: "arrow.down.circle", tint: Primitive.orangeDeep)
                }
            }

            Spacer(minLength: 0)
        }
    }

    private var facts: some View {
        SurfaceCard {
            VStack(spacing: Metrics.space2) {
                if !entry.author.isEmpty {
                    KeyValueRow(key: "作者", value: entry.author)
                }
                if !entry.license.isEmpty {
                    KeyValueRow(key: "授權", value: entry.license)
                }
                if !entry.requiresHermes.isEmpty {
                    KeyValueRow(key: "需要 Hermes", value: entry.requiresHermes)
                }
                if !entry.repo.isEmpty {
                    KeyValueRow(key: "原始碼", value: entry.repo, mono: true)
                }
                if !entry.sourceURL.isEmpty, let url = URL(string: entry.sourceURL) {
                    Link(destination: url) {
                        Label("開啟原始碼", systemImage: "arrow.up.right.square")
                            .font(Typo.ui)
                            .foregroundStyle(Primitive.blue)
                    }
                }
                if !entry.docsURL.isEmpty, let url = URL(string: entry.docsURL) {
                    Link(destination: url) {
                        Label("開啟文件", systemImage: "book")
                            .font(Typo.ui)
                            .foregroundStyle(Primitive.blue)
                    }
                }
            }
        }
    }

    private var tagSection: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            SectionHeader("標籤")
            CatalogFlowTags(tags: entry.tags)
        }
    }

    private func listSection(title: String, rows: [String]) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            SectionHeader(title)
            SurfaceCard {
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    ForEach(rows, id: \.self) { row in
                        Text(row)
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textSecondary)
                    }
                }
            }
        }
    }

    // MARK: - Hub

    /// The skill's own SKILL.md and its security scan.
    ///
    /// The hub answers both by identifier, so a catalogue row that installs
    /// from the hub can show the very same two readings before it is
    /// installed.
    @ViewBuilder
    private func hubSection(identifier: String) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            SectionHeader("技能內容", subtitle: "安裝前先讀取內容並掃描")

            HStack(spacing: Metrics.space2) {
                SecondaryButton(title: "讀取 SKILL.md", systemImage: "doc.text") {
                    Task { await store.loadHubPreview(identifier: identifier) }
                }
                SecondaryButton(title: "安全掃描", systemImage: "shield.lefthalf.filled") {
                    Task { await store.runHubScan(identifier: identifier) }
                }
            }

            if store.isLoadingPreview {
                ProgressView("正在讀取 SKILL.md…")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
            } else if let error = store.hubPreviewError {
                InlineBanner(kind: .error, title: "讀不到技能內容", message: error)
            } else if let preview = store.hubPreview, store.hubPreviewIdentifier == identifier {
                SkillHubPreviewPanel(preview: preview)
            }

            if store.isScanning {
                ProgressView("正在抓取並掃描技能…")
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
            } else if let error = store.hubScanError {
                InlineBanner(kind: .error, title: "掃描失敗", message: error)
            } else if let scan = store.hubScan, store.hubScanIdentifier == identifier {
                SkillHubScanPanel(scan: scan)
            }
        }
    }

    // MARK: - Action

    @ViewBuilder
    private var actionBar: some View {
        VStack(spacing: Metrics.space2) {
            if let error = store.errorMessage {
                InlineBanner(kind: .error, title: "動作失敗", message: error)
            }

            if isInstalled {
                if entry.kind == .skills {
                    SecondaryButton(title: "移除", systemImage: "trash", role: .destructive) {
                        showUninstallConfirm = true
                    }
                } else {
                    Text("已安裝 · 版本 \(entry.version.isEmpty ? "—" : entry.version)")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity)
                }
                if hasUpdate {
                    PrimaryButton(title: "更新", systemImage: "arrow.down.circle", isLoading: isBusy) {
                        Task { await store.install(entry) }
                    }
                }
            } else {
                PrimaryButton(
                    title: "安裝",
                    systemImage: "arrow.down.circle",
                    isLoading: isBusy,
                    isEnabled: entry.isInstallable
                ) {
                    Task { await store.install(entry) }
                }
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, Metrics.space3)
        .padding(.bottom, Metrics.space2)
        .background {
            Rectangle()
                .fill(Palette.stage)
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Palette.separator)
                        .frame(height: Metrics.hairline)
                }
        }
    }
}

// MARK: - Tags

/// A wrapping row of tags.
struct CatalogFlowTags: View {
    var tags: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 6) {
                    ForEach(row, id: \.self) { tag in
                        TagPill(text: tag, tint: Palette.textSecondary)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// The tags, wrapped into rows that fit a phone.
    private var rows: [[String]] {
        var output: [[String]] = []
        var current: [String] = []
        var width: CGFloat = 0

        for tag in tags {
            let size = CGFloat(tag.count) * 7.5 + 18
            if width + size > 320, !current.isEmpty {
                output.append(current)
                current = []
                width = 0
            }
            current.append(tag)
            width += size + 6
        }
        if !current.isEmpty { output.append(current) }
        return output
    }
}
