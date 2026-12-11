import Foundation
import Observation
import SwiftUI

// MARK: - Copy

/// The wording the desktop uses for these actions, in Traditional Chinese
/// (apps/desktop/src/i18n/zh-hant_chrome.ts).
enum WorktreeCopy {
    static let addTitle = "新增工作樹"
    static let addDescription = "為這個工作樹命名分支。"
    static let branchPlaceholder = "例如 my-feature"
    static let baseBranchPlaceholder = "搜尋分支…"
    static let baseBranchNone = "未找到分支"
    static let addFailed = "無法建立工作樹"
    static let staleBackend = "請更新 Hermes 後端以在此遠端連線上建立工作樹 —— 該後端早於 git 工作樹 API。"
    static let switchTitle = "切換分支"
    static let switchFailed = "無法切換分支"
    static let branchesLoading = "正在載入分支…"
    static let noBranches = "找不到分支"
    static let removeTitle = "移除工作樹"
    static let removeFailed = "無法移除工作樹（有未提交的變更？）"
    static let forceRemove = "強制移除"
}

// MARK: - Entry point

/// The worktree action a project lane's menu opened.
struct WorktreeActionTarget: Identifiable {
    enum Action: String {
        case add
        case switchBranch
        case remove
    }

    let project: HermesProject
    let action: Action

    var id: String { project.id + ":" + action.rawValue }
}

// MARK: - Store

/// What one worktree sheet knows about the repository it acts on.
///
/// The store owns its own client, the shape the file and review screens use,
/// so the git calls need no change in the shared store.
@MainActor
@Observable
final class WorktreeStore {
    private(set) var branches: [GitBranch] = []
    private(set) var baseBranches: [GitBaseBranch] = []
    private(set) var worktrees: [GitWorktree] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configured = false

    func configure(with settings: AppSettings) async {
        guard !configured else { return }
        configured = true
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
    }

    func loadBranches(path: String) async {
        isLoading = true
        errorMessage = nil
        do {
            branches = try await client.gitBranches(path: path)
        } catch {
            errorMessage = Self.message(for: error)
        }
        isLoading = false
    }

    func loadBaseBranches(path: String) async {
        isLoading = true
        errorMessage = nil
        do {
            baseBranches = try await client.gitBaseBranches(path: path)
        } catch {
            errorMessage = Self.message(for: error)
        }
        isLoading = false
    }

    func loadWorktrees(path: String) async {
        isLoading = true
        errorMessage = nil
        do {
            worktrees = try await client.gitWorktrees(path: path)
        } catch {
            errorMessage = Self.message(for: error)
        }
        isLoading = false
    }

    /// Create a worktree and answer where it landed.
    func addWorktree(path: String, branch: String, base: String?) async throws -> String {
        let response = try await client.gitAddWorktree(path: path, branch: branch, base: base)
        return response.path ?? response.repoRoot ?? ""
    }

    /// Move the repository's own working directory onto a branch.
    func switchBranch(path: String, branch: String) async throws -> String {
        try await client.gitSwitchBranch(path: path, branch: branch)
    }

    /// Remove a worktree, optionally discarding what it still holds.
    func removeWorktree(path: String, worktreePath: String, force: Bool) async throws -> String {
        try await client.gitRemoveWorktree(path: path, worktreePath: worktreePath, force: force)
    }

    /// The message a failure shows.
    ///
    /// A gateway without the git routes answers 404, and the desktop names
    /// that case itself (worktreeStaleBackend). Every other failure carries
    /// git's own words, which is what says whether a worktree is dirty.
    static func message(for error: Error) -> String {
        if HermesError.isMissingFeature(error) {
            return WorktreeCopy.staleBackend
        }
        if let hermes = error as? HermesError, let detail = hermes.gitDetail {
            return detail
        }
        return (error as? LocalizedError)?.errorDescription ?? "發生未知的錯誤。"
    }

    /// Whether a failed removal is asking for the force flag.
    ///
    /// The desktop reads the same words out of git's message
    /// (apps/desktop/src/app/chat/sidebar/projects/entered-content.tsx).
    static func asksForForce(_ error: Error) -> Bool {
        let text: String
        if let hermes = error as? HermesError, let detail = hermes.gitDetail {
            text = detail
        } else {
            text = (error as? LocalizedError)?.errorDescription ?? ""
        }
        return text.range(
            of: "force|modified|untracked|dirty|locked|contains",
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }
}

// MARK: - Add a worktree

/// The desktop's "新增工作樹" dialog, as a sheet.
///
/// The desktop names the branch, picks the base it forks from and creates the
/// worktree in one submit (worktree-dialog.tsx). The phone asks the same
/// three questions. It does not open a conversation afterwards: that needs the
/// session store to start a run inside the new folder, which is a core change
/// this port has not made yet.
struct AddWorktreeSheet: View {
    let project: HermesProject
    let onCreated: (String) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(HermesStore.self) private var store
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var worktrees = WorktreeStore()
    @State private var branchName = ""
    @State private var selectedBase: String?
    @State private var showBasePicker = false
    @State private var isSubmitting = false
    @State private var failure: String?
    /// The worktree that was just created, so the sheet can offer to open a
    /// conversation inside it.
    @State private var createdPath: String?

    private var repoPath: String { project.rootPath ?? "" }

    private var trimmedBranch: String {
        branchName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent {
                        Text(repoPath)
                            .font(Typo.monoSmall)
                            .foregroundStyle(Palette.textSecondary)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    } label: {
                        Text(project.name)
                            .font(Typo.body)
                    }
                } header: {
                    Text("專案")
                } footer: {
                    Text(WorktreeCopy.addDescription)
                }

                Section {
                    TextField(WorktreeCopy.branchPlaceholder, text: $branchName)
                        .font(Typo.field)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("分支名稱")
                }

                baseSection

                if let failure {
                    Section {
                        InlineBanner(kind: .error, title: WorktreeCopy.addFailed, message: failure)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets(
                                top: Metrics.space2,
                                leading: Metrics.space4,
                                bottom: Metrics.space2,
                                trailing: Metrics.space4
                            ))
                    }
                }

                if let createdPath {
                    Section {
                        Text("已建立工作樹：\(createdPath)")
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textSecondary)
                        PrimaryButton(
                            title: "在這個目錄開新對話",
                            systemImage: "bubble.left.and.bubble.right"
                        ) {
                            openSession(in: createdPath)
                        }
                        Button("完成") { dismiss() }
                    } header: {
                        Text("已建立")
                    }
                }
            }
            .navigationTitle(WorktreeCopy.addTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                // Once the worktree exists the branch name is spent: sending it
                // again would ask git for a tree it already made.
                if createdPath == nil { submitBar }
            }
            .sheet(isPresented: $showBasePicker) {
                BaseBranchPickerSheet(branches: worktrees.baseBranches) { name in
                    selectedBase = name
                }
            }
            .task {
                await worktrees.configure(with: settings)
                guard !repoPath.isEmpty else { return }
                await worktrees.loadBaseBranches(path: repoPath)
                // The desktop preselects the default branch, or the first one
                // it finds (base-branch-picker.tsx).
                selectedBase = worktrees.baseBranches.first(where: { $0.isDefault == true })?.name
                    ?? worktrees.baseBranches.first?.name
            }
        }
    }

    @ViewBuilder
    private var baseSection: some View {
        Section {
            if worktrees.isLoading {
                HStack(spacing: Metrics.space2) {
                    ProgressView().controlSize(.small)
                    Text(WorktreeCopy.branchesLoading)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                }
            } else if let message = worktrees.errorMessage {
                InlineBanner(kind: .error, title: message)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(
                        top: Metrics.space2,
                        leading: Metrics.space4,
                        bottom: Metrics.space2,
                        trailing: Metrics.space4
                    ))
            } else if worktrees.baseBranches.isEmpty {
                Text(WorktreeCopy.baseBranchNone)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textSecondary)
            } else {
                Button {
                    showBasePicker = true
                } label: {
                    HStack {
                        Text(selectedBase ?? WorktreeCopy.baseBranchNone)
                            .font(Typo.body)
                            .foregroundStyle(
                                selectedBase == nil ? Palette.textSecondary : Palette.textPrimary
                            )
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("基底分支")
        } footer: {
            Text("新分支會從這個分支分出來。")
        }
    }

    private var submitBar: some View {
        VStack(spacing: 0) {
            Divider()
            PrimaryButton(
                title: WorktreeCopy.addTitle,
                systemImage: "plus.square.on.square",
                isLoading: isSubmitting,
                isEnabled: !trimmedBranch.isEmpty && !repoPath.isEmpty
            ) {
                submit()
            }
            .padding(.horizontal, Metrics.space4)
            .padding(.vertical, Metrics.space3)
        }
        .background(Palette.elevated)
    }

    private func submit() {
        let branch = trimmedBranch
        guard !branch.isEmpty else { return }
        isSubmitting = true
        failure = nil
        Task { @MainActor in
            do {
                let path = try await worktrees.addWorktree(
                    path: repoPath,
                    branch: branch,
                    base: selectedBase
                )
                isSubmitting = false
                onCreated(path)
                // The sheet stays up: the desktop opens the new conversation
                // right away (worktree-dialog.tsx, requestStartWorkSession),
                // and the phone offers the same step without taking it.
                createdPath = path
            } catch {
                isSubmitting = false
                failure = WorktreeStore.message(for: error)
            }
        }
    }

    /// Open a conversation inside the worktree that was just created.
    ///
    /// The desktop creates the session as soon as the worktree exists
    /// (worktree-dialog.tsx, requestStartWorkSession); the phone mints the
    /// session on the first message, so what is carried over is the
    /// directory (HermesStore.startNewSession(inWorkingDirectory:)).
    private func openSession(in path: String) {
        store.startNewSession(inWorkingDirectory: path)
        router.selectedTab = .chat
        dismiss()
    }
}

/// The base branch list, with the desktop's searchable combobox.
struct BaseBranchPickerSheet: View {
    let branches: [GitBaseBranch]
    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [GitBaseBranch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return branches }
        return branches.filter { $0.name.lowercased().contains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    SearchField(text: $query, placeholder: WorktreeCopy.baseBranchPlaceholder)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(
                            top: Metrics.space2,
                            leading: Metrics.space4,
                            bottom: Metrics.space2,
                            trailing: Metrics.space4
                        ))
                }

                if filtered.isEmpty {
                    Section {
                        Text(WorktreeCopy.baseBranchNone)
                            .font(Typo.callout)
                            .foregroundStyle(Palette.textSecondary)
                    }
                } else {
                    Section {
                        ForEach(filtered) { branch in
                            Button {
                                onPick(branch.name)
                                dismiss()
                            } label: {
                                HStack(spacing: Metrics.space2) {
                                    Text(branch.name)
                                        .font(Typo.body)
                                        .foregroundStyle(Palette.textPrimary)
                                    Spacer()
                                    if branch.isRemote == true {
                                        TagPill(text: "遠端", tint: Palette.textTertiary)
                                    }
                                    if branch.isDefault == true {
                                        TagPill(text: "預設", tint: Palette.badgeAmber)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("基底分支")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Switch a branch

/// The desktop's lane switch, as a sheet.
///
/// The desktop changes the branch of the main checkout silently, as the last
/// step of opening a session on another branch
/// (apps/desktop/src/app/chat/sidebar/projects/workspace-group.tsx). The
/// phone asks first: the switch moves the repository's own working directory,
/// so the sheet names the branch and waits for a confirmation.
struct SwitchBranchSheet: View {
    let project: HermesProject
    let onSwitched: (String) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var store = WorktreeStore()
    @State private var query = ""
    @State private var pending: GitBranch?
    @State private var isSubmitting = false
    @State private var failure: String?

    private var repoPath: String { project.rootPath ?? "" }

    /// The branch the repository's own working directory is on.
    private var currentBranch: String? {
        store.worktrees.first(where: { $0.isMain == true })?.branch
    }

    /// The checkout the switch acts on.
    ///
    /// The desktop switches the repo's own root path
    /// (apps/desktop/src/app/chat/sidebar/projects/workspace-groups.ts), so
    /// the phone follows git's own answer for which tree is the main one
    /// rather than assuming the project folder is it.
    private var mainCheckoutPath: String {
        store.worktrees.first(where: { $0.isMain == true })?.path ?? repoPath
    }

    private var filtered: [GitBranch] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return store.branches }
        return store.branches.filter { $0.name.lowercased().contains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.isLoading {
                    ProgressView(WorktreeCopy.branchesLoading)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let message = store.errorMessage {
                    InlineBanner(kind: .error, title: message)
                        .padding(Metrics.space4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if store.branches.isEmpty {
                    EmptyStateView(
                        systemImage: "arrow.triangle.branch",
                        title: WorktreeCopy.noBranches,
                        message: "這個資料夾不是 git 儲存庫，或它還沒有任何分支。"
                    )
                } else {
                    branchList
                }
            }
            .navigationTitle(WorktreeCopy.switchTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .alert(
                Text(WorktreeCopy.switchTitle),
                isPresented: Binding(
                    get: { pending != nil },
                    set: { if !$0 { pending = nil } }
                ),
                presenting: pending
            ) { branch in
                Button("切換分支") { commit(branch) }
                Button("取消", role: .cancel) { pending = nil }
            } message: { branch in
                Text("主要工作目錄會切換到「\(branch.name)」。切換之後，主要工作目錄就以這個分支為版本，工作目錄裡還沒提交的變更可能讓切換失敗。")
            }
            .task {
                await store.configure(with: settings)
                guard !repoPath.isEmpty else { return }
                await store.loadWorktrees(path: repoPath)
                await store.loadBranches(path: repoPath)
            }
        }
    }

    private var branchList: some View {
        List {
            Section {
                SearchField(text: $query, placeholder: WorktreeCopy.baseBranchPlaceholder)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(
                        top: Metrics.space2,
                        leading: Metrics.space4,
                        bottom: Metrics.space2,
                        trailing: Metrics.space4
                    ))
            }

            Section {
                ForEach(filtered) { branch in
                    branchRow(branch)
                }
            } footer: {
                Text("這個清單只列出 git 知道的分支。遠端的分支要先建立工作樹才能切換。")
            }

            if let failure {
                Section {
                    InlineBanner(kind: .error, title: WorktreeCopy.switchFailed, message: failure)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(
                            top: Metrics.space2,
                            leading: Metrics.space4,
                            bottom: Metrics.space2,
                            trailing: Metrics.space4
                        ))
                }
            }
        }
        .overlay {
            if isSubmitting {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func branchRow(_ branch: GitBranch) -> some View {
        let reason = blockedReason(for: branch)
        return Button {
            pending = branch
        } label: {
            HStack(spacing: Metrics.space2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(branch.name)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    if let reason {
                        Text(reason)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
                Spacer()
                if branch.isDefault == true {
                    TagPill(text: "預設", tint: Palette.badgeAmber)
                }
                if branch.isRemote == true {
                    TagPill(text: "遠端", tint: Palette.textTertiary)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(reason != nil)
    }

    /// Why a branch cannot be switched to.
    ///
    /// Git refuses to check out a branch that another worktree already holds,
    /// and a remote-tracking ref with no local head is not a branch at all.
    private func blockedReason(for branch: GitBranch) -> String? {
        if let currentBranch, branch.name == currentBranch {
            return "目前分支"
        }
        if branch.isRemote == true {
            return "只有遠端版本，請先建立工作樹"
        }
        if branch.checkedOut == true {
            return "已在其他工作樹簽出"
        }
        return nil
    }

    private func commit(_ branch: GitBranch) {
        pending = nil
        isSubmitting = true
        failure = nil
        Task { @MainActor in
            do {
                let name = try await store.switchBranch(
                    path: mainCheckoutPath,
                    branch: branch.name
                )
                isSubmitting = false
                onSwitched(name)
                dismiss()
            } catch {
                isSubmitting = false
                failure = WorktreeStore.message(for: error)
            }
        }
    }
}

// MARK: - Remove a worktree

/// The desktop's remove confirmation, as a sheet.
///
/// The desktop offers two ways out of a worktree: take it out of git, or
/// hide its lane and leave the folder on disk
/// (apps/desktop/src/app/chat/sidebar/projects/entered-content.tsx). The
/// phone has no sidebar lane to hide, so only the git removal is offered.
struct RemoveWorktreeSheet: View {
    let project: HermesProject
    let onRemoved: (String) -> Void

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var store = WorktreeStore()
    @State private var pending: GitWorktree?
    @State private var forceTarget: GitWorktree?
    @State private var isSubmitting = false
    @State private var failure: String?

    private var repoPath: String { project.rootPath ?? "" }

    /// The worktrees that can be taken out: the repository's own working
    /// directory is not one of them.
    private var removable: [GitWorktree] {
        store.worktrees.filter { $0.isMain != true }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.isLoading {
                    ProgressView(WorktreeCopy.branchesLoading)
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textSecondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let message = store.errorMessage {
                    InlineBanner(kind: .error, title: message)
                        .padding(Metrics.space4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if removable.isEmpty {
                    EmptyStateView(
                        systemImage: "square.stack.3d.up.slash",
                        title: "沒有可移除的工作樹",
                        message: "這個儲存庫只有主要工作目錄，沒有可以移除的工作樹。"
                    )
                } else {
                    worktreeList
                }
            }
            .navigationTitle(WorktreeCopy.removeTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .alert(
                Text(WorktreeCopy.removeTitle),
                isPresented: Binding(
                    get: { pending != nil },
                    set: { if !$0 { pending = nil } }
                ),
                presenting: pending
            ) { worktree in
                Button(WorktreeCopy.removeTitle, role: .destructive) { commit(worktree) }
                Button("取消", role: .cancel) { pending = nil }
            } message: { worktree in
                Text("從 git 中移除「\(worktree.branch ?? worktree.path)」（刪除工作樹目錄，但保留分支）。")
            }
            .alert(
                Text(WorktreeCopy.forceRemove),
                isPresented: Binding(
                    get: { forceTarget != nil },
                    set: { if !$0 { forceTarget = nil } }
                ),
                presenting: forceTarget
            ) { worktree in
                Button(WorktreeCopy.forceRemove, role: .destructive) { commitForce(worktree) }
                Button("取消", role: .cancel) { forceTarget = nil }
            } message: { worktree in
                Text("此工作樹有未提交的變更。強制移除會捨棄這些變更並刪除工作樹目錄，分支則保留。")
            }
            .task {
                await store.configure(with: settings)
                guard !repoPath.isEmpty else { return }
                await store.loadWorktrees(path: repoPath)
            }
        }
    }

    private var worktreeList: some View {
        List {
            Section {
                ForEach(removable) { worktree in
                    Button {
                        pending = worktree
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: Metrics.space2) {
                                Text(worktree.branch ?? "（未簽出分支）")
                                    .font(Typo.body)
                                    .foregroundStyle(Palette.textPrimary)
                                Spacer()
                                if worktree.detached == true {
                                    TagPill(text: "已分離", tint: Palette.textTertiary)
                                }
                                if worktree.locked == true {
                                    TagPill(text: "已鎖定", tint: Palette.badgeAmber)
                                }
                            }
                            Text(worktree.path)
                                .font(Typo.monoSmall)
                                .foregroundStyle(Palette.textTertiary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .buttonStyle(.plain)
                }
            } footer: {
                Text("移除會刪除工作樹目錄，分支本身會保留。")
            }

            if let failure {
                Section {
                    InlineBanner(kind: .error, title: WorktreeCopy.removeFailed, message: failure)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets(
                            top: Metrics.space2,
                            leading: Metrics.space4,
                            bottom: Metrics.space2,
                            trailing: Metrics.space4
                        ))
                }
            }
        }
        .overlay {
            if isSubmitting {
                ProgressView().controlSize(.small)
            }
        }
    }

    private func commit(_ worktree: GitWorktree) {
        pending = nil
        isSubmitting = true
        failure = nil
        Task { @MainActor in
            do {
                let removed = try await store.removeWorktree(
                    path: repoPath,
                    worktreePath: worktree.path,
                    force: false
                )
                isSubmitting = false
                onRemoved(removed)
                dismiss()
            } catch {
                isSubmitting = false
                // A tree that still holds changes refuses to go; the desktop
                // asks a second time before throwing the changes away.
                if WorktreeStore.asksForForce(error) {
                    forceTarget = worktree
                } else {
                    failure = WorktreeStore.message(for: error)
                }
            }
        }
    }

    private func commitForce(_ worktree: GitWorktree) {
        forceTarget = nil
        isSubmitting = true
        failure = nil
        Task { @MainActor in
            do {
                let removed = try await store.removeWorktree(
                    path: repoPath,
                    worktreePath: worktree.path,
                    force: true
                )
                isSubmitting = false
                onRemoved(removed)
                dismiss()
            } catch {
                isSubmitting = false
                failure = WorktreeStore.message(for: error)
            }
        }
    }
}
