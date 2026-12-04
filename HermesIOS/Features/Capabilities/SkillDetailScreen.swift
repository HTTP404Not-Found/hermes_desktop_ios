import SwiftUI
import UIKit

/// One skill in full: its metadata, its SKILL.md and the switches that
/// decide whether the agent may use it.
struct SkillDetailScreen: View {
    let skill: SkillInfo
    let store: CapabilitiesStore

    @State private var content = ""
    @State private var document = SkillDocument()
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var editorDraft = ""
    @State private var isEditing = false
    @State private var isSaving = false

    /// The skill as the store currently holds it — a toggle made here has
    /// to be reflected in the header right away.
    private var current: SkillInfo {
        store.skills.first(where: { $0.name == skill.name }) ?? skill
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
                    bodySections
                }
            }
            .frame(maxWidth: Metrics.columnPage)
            .padding(Metrics.gutter)
        }
        .background(Palette.canvas)
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadContent() }
        .safeAreaInset(edge: .bottom) { actionBar }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if current.provenanceKind.isEditable {
                        Button {
                            Task { await beginEditing() }
                        } label: {
                            Label("編輯 SKILL.md", systemImage: "square.and.pencil")
                        }
                    }
                    Button {
                        Task { await store.setSkillLocked(current, locked: !(current.locked ?? false)) }
                    } label: {
                        Label(
                            (current.locked ?? false) ? "解除鎖定" : "鎖定技能",
                            systemImage: (current.locked ?? false) ? "lock.open" : "lock"
                        )
                    }
                    Button {
                        UIPasteboard.general.string = content
                    } label: {
                        Label("複製內容", systemImage: "doc.on.doc")
                    }
                    .disabled(content.isEmpty)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $isEditing) {
            NavigationStack {
                skillEditor
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            Text(current.name)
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
                TagPill(text: current.categoryLabel, systemImage: "folder", tint: Primitive.violet)
                TagPill(
                    text: current.provenanceKind.title,
                    systemImage: current.provenanceKind.systemImage,
                    tint: Palette.textSecondary
                )
                if current.locked == true {
                    TagPill(text: "已鎖定", systemImage: "lock.fill", tint: Palette.badgeAmber)
                }
            }
        }
    }

    // MARK: - Body

    @ViewBuilder
    private var bodySections: some View {
        if !document.entries.isEmpty {
            SurfaceCard {
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    SectionHeader("中繼資料")
                    ForEach(document.entries) { entry in
                        KeyValueRow(key: entry.key, value: entry.value, mono: true)
                    }
                }
            }
        }

        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                SectionHeader("SKILL.md")
                if CapabilityText.trimmed(document.body).isEmpty {
                    Text("這個技能沒有內文。")
                        .font(Typo.callout)
                        .foregroundStyle(Palette.textTertiary)
                } else {
                    MarkdownText(source: CapabilityText.trimmed(document.body))
                }
            }
        }

        InlineBanner(
            kind: .info,
            title: "變更只會套用到新的對話",
            message: "已經開始的對話仍會用舊的技能設定。"
        )
    }

    // MARK: - Actions

    private var actionBar: some View {
        VStack(spacing: Metrics.space2) {
            PrimaryButton(
                title: current.isEnabled ? "停用技能" : "啟用技能",
                systemImage: current.isEnabled ? "pause.circle" : "play.circle",
                accent: current.isEnabled ? Primitive.gray : Primitive.blue
            ) {
                Task { await store.setSkillEnabled(current, enabled: !current.isEnabled) }
            }
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.top, Metrics.space2)
        .padding(.bottom, Metrics.space2)
        .background(.bar)
    }

    // MARK: - Editor

    private var skillEditor: some View {
        VStack(spacing: 0) {
            TextEditor(text: $editorDraft)
                .font(Typo.mono)
                .foregroundStyle(Palette.textPrimary)
                .scrollContentBackground(.hidden)
                .background(Palette.sunken)
                .padding(Metrics.space2)
                .overlay(alignment: .topLeading) {
                    Text("SKILL.md")
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textTertiary)
                        .padding(.horizontal, Metrics.space3)
                        .padding(.vertical, Metrics.space2)
                        .background(Palette.sunken)
                }

            if let error = errorMessage {
                InlineBanner(kind: .error, title: "儲存失敗", message: error)
                    .padding(Metrics.gutter)
            }
        }
        .navigationTitle("編輯 SKILL.md")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("取消") { isEditing = false }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("儲存") { Task { await saveEdit() } }
                    .disabled(isSaving)
            }
        }
    }

    // MARK: - Loading

    private func loadContent() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            content = try await store.skillContent(name: current.name)
            document = SkillDocument.parse(content)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    private func beginEditing() async {
        errorMessage = nil
        do {
            let node = try await store.skillNode(name: current.name)
            editorDraft = node.content ?? content
            isEditing = true
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    private func saveEdit() async {
        isSaving = true
        defer { isSaving = false }

        do {
            try await store.saveSkillContent(name: current.name, content: editorDraft)
            content = editorDraft
            document = SkillDocument.parse(content)
            isEditing = false
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }
}
