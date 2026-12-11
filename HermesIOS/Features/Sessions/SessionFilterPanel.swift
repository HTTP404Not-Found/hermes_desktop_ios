import SwiftUI

/// The filter and view panel, as a sheet.
///
/// The desktop keeps the same controls in one dropdown
/// (apps/desktop/src/app/chat/sidebar/filter-menu.tsx); a phone gives them
/// room to breathe and shows each group as a section of its own.
struct SessionFilterPanel: View {
    let filters: SessionFilterStore
    let projects: [HermesProject]
    let profiles: [ProfileInfo]
    /// Whether any conversation reports spend: the desktop keeps the cost
    /// field out of the menu until one does.
    let hasCost: Bool
    /// The pull requests the gateway could read.
    let pullRequests: SessionPullRequestBucketStore
    /// Whether the pull-request row field has anything to show at all.
    let showsPRRowField: Bool
    /// Whether the profile boxes narrow anything: a list scoped to one
    /// profile is already that profile's, so the boxes only matter when the
    /// list covers every profile.
    let narrowsByProfile: Bool
    /// How the list is grouped right now.
    ///
    /// The desktop offers "顯示所有工作階段" only while the list is grouped
    /// by project (apps/desktop/src/app/chat/sidebar/filter-menu.tsx:306-312);
    /// in the other groupings the project lanes are not on screen, so the
    /// switch would have nothing to speak about.
    var groupingMode: SessionGroupingMode = .date
    /// The scope side effect of the archived switch.
    let onShowArchived: (Bool) -> Void
    /// What a reset touches outside the filters themselves.
    let onResetDefaults: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(AppSettings.self) private var settings

    private var accent: Color { settings.accent.fill }

    var body: some View {
        NavigationStack {
            List {
                if let error = pullRequests.errorMessage {
                    Section {
                        InlineBanner(kind: .warning, title: "PR 篩選沒有顯示", message: error)
                            .listRowInsets(EdgeInsets(
                                top: Metrics.space3,
                                leading: Metrics.space4,
                                bottom: Metrics.space3,
                                trailing: Metrics.space4
                            ))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }

                rowFieldSection
                statusSection
                pullRequestSection
                projectSection
                profileSection
                viewSection
                resetSection
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Palette.canvas)
            .navigationTitle("篩選與顯示")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    // MARK: - The row fields

    private var rowFieldSection: some View {
        Section {
            ForEach(availableFields) { field in
                FilterOptionRow(
                    title: field.title,
                    systemImage: field.systemImage,
                    isSelected: filters.rowFields.contains(field)
                ) {
                    toggle(field)
                }
            }
        } header: {
            Text("顯示")
        } footer: {
            Text("列上只會出現勾選的欄位；沒有勾的欄位不會顯示。")
        }
    }

    /// The fields the menu offers.
    ///
    /// The desktop keeps the cost field out of the menu until a conversation
    /// actually reports spend (filter-menu.tsx, `rowMetaOptions`), and keeps
    /// the pull-request field out until the git list answers.
    private var availableFields: [SessionRowField] {
        SessionRowField.menuOrder.filter { field in
            switch field {
            case .cost:
                return hasCost || filters.rowFields.contains(.cost)
            case .preview:
                // The preview is a card line: the one-line row has nowhere
                // to put it, so the desktop does not offer the field while
                // the rows are one-line
                // (apps/desktop/src/app/chat/sidebar/filter-menu.tsx:221-232).
                return filters.cardRows
            case .pr:
                return showsPRRowField
            default:
                return true
            }
        }
    }

    private func toggle(_ field: SessionRowField) {
        if filters.rowFields.contains(field) {
            filters.rowFields.remove(field)
        } else {
            filters.rowFields.insert(field)
        }
    }

    // MARK: - The status buckets

    private var statusSection: some View {
        Section {
            ForEach(SessionStatusBucket.selectable) { bucket in
                FilterOptionRow(
                    title: bucket.title,
                    systemImage: bucket.systemImage,
                    isSelected: filters.statusBuckets.contains(bucket)
                ) {
                    toggle(bucket)
                }
            }
        } header: {
            Text("狀態")
        } footer: {
            Text("勾選的狀態會一起留下；沒有勾選的狀態，它的對話會被隱藏。")
        }
    }

    private func toggle(_ bucket: SessionStatusBucket) {
        if filters.statusBuckets.contains(bucket) {
            filters.statusBuckets.remove(bucket)
        } else {
            filters.statusBuckets.insert(bucket)
        }
    }

    // MARK: - The pull-request buckets

    /// The pull-request buckets, when the gateway could read them.
    ///
    /// `gh` only exists where the checkout does, so on a backend without it
    /// the whole group stays out of the menu rather than filtering everything
    /// away (filter-menu.tsx, `prAvailable`).
    @ViewBuilder
    private var pullRequestSection: some View {
        if pullRequests.isAvailable {
            Section {
                if pullRequests.isLoading {
                    HStack(spacing: Metrics.space2) {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在讀取 pull request…")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
                ForEach(SessionPullRequestBucket.allCases) { bucket in
                    FilterOptionRow(
                        title: bucket.title,
                        systemImage: bucket.systemImage,
                        isSelected: filters.prBuckets.contains(bucket)
                    ) {
                        toggle(bucket)
                    }
                }
            } header: {
                Text("提取請求")
            } footer: {
                Text("勾選的 pull request 狀態會一起留下。")
            }
        }
    }

    private func toggle(_ bucket: SessionPullRequestBucket) {
        if filters.prBuckets.contains(bucket) {
            filters.prBuckets.remove(bucket)
        } else {
            filters.prBuckets.insert(bucket)
        }
    }

    // MARK: - The projects

    @ViewBuilder
    private var projectSection: some View {
        // The desktop only offers the project boxes once there is more than
        // one project: with a single project the lane is already the filter.
        if projects.count > 1 {
            Section {
                ForEach(projectOptions, id: \.key) { option in
                    FilterOptionRow(
                        title: option.title,
                        systemImage: option.systemImage,
                        isSelected: filters.projectFilter.contains(option.key)
                    ) {
                        toggleProject(option.key)
                    }
                }
            } header: {
                Text("專案")
            } footer: {
                Text("只留下勾選的專案；「未分組」是不屬於任何專案的對話。")
            }
        }
    }

    private var projectOptions: [(key: String, title: String, systemImage: String)] {
        var options = projects.map {
            (key: $0.id, title: $0.name, systemImage: "folder")
        }
        options.append((
            key: SessionFilterStore.noProjectKey,
            title: "未分組",
            systemImage: "tray"
        ))
        return options
    }

    private func toggleProject(_ key: String) {
        if filters.projectFilter.contains(key) {
            filters.projectFilter.remove(key)
        } else {
            filters.projectFilter.insert(key)
        }
    }

    // MARK: - The profiles

    @ViewBuilder
    private var profileSection: some View {
        if narrowsByProfile {
            Section {
                ForEach(profileOptions, id: \.key) { option in
                    FilterOptionRow(
                        title: option.title,
                        systemImage: option.systemImage,
                        isSelected: filters.profileFilter.contains(option.key)
                    ) {
                        toggleProfile(option.key)
                    }
                }
            } header: {
                Text("設定檔")
            } footer: {
                Text("只留下勾選的設定檔；「預設」是沒有指定設定檔的對話。")
            }
        }
    }

    private var profileOptions: [(key: String, title: String, systemImage: String)] {
        var options = profiles.map {
            (key: $0.name, title: $0.title, systemImage: "person")
        }
        options.append((
            key: SessionFilterStore.defaultProfileKey,
            title: "預設",
            systemImage: "person.crop.circle"
        ))
        return options
    }

    private func toggleProfile(_ key: String) {
        if filters.profileFilter.contains(key) {
            filters.profileFilter.remove(key)
        } else {
            filters.profileFilter.insert(key)
        }
    }

    // MARK: - The view

    private var viewSection: some View {
        Section {
            if groupingMode == .project {
                Toggle(isOn: Binding(
                    get: { filters.showAllSessions },
                    set: { filters.showAllSessions = $0 }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("顯示所有工作階段")
                            .font(Typo.body)
                            .foregroundStyle(Palette.textPrimary)
                        Text("關閉時，專案分組只預覽每一個專案最近的對話。")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
                .tint(accent)
            }

            // The desktop's row shape: the one-line row ships, and the
            // inbox-style card opts in
            // (apps/desktop/src/app/chat/sidebar/filter-menu.tsx:317-319).
            // Only the card has room for the preview.
            Toggle(isOn: Binding(
                get: { filters.cardRows },
                set: { filters.cardRows = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("收件匣樣式")
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    Text("開著時，每場對話以卡片呈現，標題下方多一行預覽。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
            .tint(accent)

            Toggle(isOn: Binding(
                get: { filters.showArchived },
                set: { newValue in
                    filters.showArchived = newValue
                    onShowArchived(newValue)
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已封存")
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    Text("改看已封存的對話，而不是未封存的。")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
            }
            .tint(accent)
        } header: {
            Text("檢視")
        }
    }

    // MARK: - The reset

    private var resetSection: some View {
        Section {
            Button {
                // The list owns the reset: it also drops the sort and the
                // grouping, which live outside this panel.
                onResetDefaults()
            } label: {
                Label("重設為預設值", systemImage: "arrow.counterclockwise")
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
            }
        } footer: {
            Text("把欄位、篩選與檢視恢復成桌面的預設：列欄位是預覽與已更新，狀態與 pull request 的篩選全部勾選。")
        }
    }
}

// MARK: - One option

/// One checkable row of the panel.
private struct FilterOptionRow: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: Metrics.space3) {
                Image(systemName: systemImage)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(width: 20)

                Text(title)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Palette.textPrimary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isSelected ? "已勾選" : "未勾選")
    }
}
