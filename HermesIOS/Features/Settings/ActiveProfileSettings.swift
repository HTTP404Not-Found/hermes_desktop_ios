import SwiftUI

/// The current profile — the desktop's sidebar profile switcher.
///
/// The desktop swaps the live gateway onto the target profile's backend
/// (apps/desktop/src/app/chat/sidebar/profile-switcher.tsx, `selectProfile`);
/// the phone talks to one gateway, so the profile rides on every request as
/// `?profile=` and the lists are re-read from the new profile's home. The
/// gateway's `POST /api/profiles/active` is not the way here: it only moves
/// the sticky active profile and never retargets a running dashboard.
///
/// The switcher sits in the settings screen because the phone's sidebar is
/// the conversation list, not a profile rail.
struct ActiveProfileSettingsView: View {
    @Environment(HermesStore.self) private var store

    @State private var isLoading = false
    /// The profile a switch is running for, so only that row shows a spinner.
    @State private var switchingTo: String?

    var body: some View {
        List {
            currentSection

            if isLoading {
                Section {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("讀取設定檔中…")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            } else if store.profiles.isEmpty {
                Section {
                    EmptyStateView(
                        systemImage: "person.crop.circle.badge.questionmark",
                        title: "沒有設定檔",
                        message: "這個閘道沒有列出任何設定檔。"
                    )
                    .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(store.profiles) { profile in
                        row(profile)
                    }
                } header: {
                    SettingsSectionLabel(title: "設定檔")
                } footer: {
                    Text("選一個設定檔之後，帶著 profile 參數的請求都會改到那個設定檔，對話清單也會跟著換成那個設定檔的對話。")
                }
            }

            if let error = store.lastError {
                Section {
                    InlineBanner(kind: .error, title: "切換失敗", message: error)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("目前設定檔")
        .task { await load() }
        .refreshable { await load() }
    }

    // MARK: - Sections

    private var currentSection: some View {
        Section {
            SettingsValueRow(
                title: "現在的設定檔",
                value: currentTitle,
                systemImage: "person.crop.circle.fill",
                tint: Primitive.violet
            )
        } header: {
            SettingsSectionLabel(title: "目前設定檔")
        }
    }

    private func row(_ profile: ProfileInfo) -> some View {
        let isCurrent = profile.name == currentName
        let isSwitching = switchingTo == profile.name
        return Button {
            Task { await select(profile) }
        } label: {
            HStack(spacing: 12) {
                IconTile(
                    systemImage: isCurrent ? "checkmark.circle.fill" : "person.crop.circle",
                    colors: [Primitive.violet, Primitive.blue],
                    size: 30
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.title)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                    Text(profile.name)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textTertiary)
                }
                Spacer(minLength: 8)
                if isSwitching {
                    ProgressView().controlSize(.small)
                } else if isCurrent {
                    TagPill(text: "使用中", systemImage: "checkmark", tint: Primitive.greenDeep)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isCurrent || switchingTo != nil)
    }

    // MARK: - State

    /// The profile the phone is pointed at. Nothing picked yet means the
    /// gateway's own home, which is the default profile.
    private var currentName: String {
        store.activeProfileName
            ?? store.profiles.first(where: { $0.isDefault == true })?.name
            ?? ""
    }

    private var currentTitle: String {
        if let name = store.activeProfileName {
            return store.profiles.first(where: { $0.name == name })?.title ?? name
        }
        return store.profiles.first(where: { $0.isDefault == true })?.title ?? "預設"
    }

    // MARK: - Actions

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        await store.loadProfiles()
    }

    private func select(_ profile: ProfileInfo) async {
        store.clearError()
        switchingTo = profile.name
        defer { switchingTo = nil }
        await store.setActiveProfile(profile.name)
    }
}
