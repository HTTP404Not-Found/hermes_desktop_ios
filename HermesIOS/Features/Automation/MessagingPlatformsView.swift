import SwiftUI

/// The chat platforms the agent can answer on.
///
/// The desktop splits this into a list and a detail pane; a phone keeps the
/// list and puts the detail in a sheet, so the connection state, the
/// credentials and the pairing requests are one tap away without leaving the
/// page.
struct MessagingPlatformsView: View {

    @Environment(AppSettings.self) private var settings

    @State private var store = MessagingStore()
    @State private var query = ""
    @State private var selected: AutoPlatform?
    @State private var notice: String?

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()
            content
        }
        .navigationTitle("訊息平台")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "搜尋平台")
        .refreshable { await store.load() }
        .task {
            await store.configure(with: settings)
            await store.load()
        }
        .sheet(item: $selected) { platform in
            MessagingPlatformDetailView(platform: platform, store: store)
        }
        .overlay(alignment: .top) { noticeBanner }
        .onChange(of: store.notice) { _, value in
            guard let value else { return }
            store.clearNotice()
            flash(value)
        }
    }

    @ViewBuilder
    private var content: some View {
        AutoPlaceholder(
            isLoading: store.isLoading,
            isEmpty: filtered.isEmpty,
            errorMessage: store.errorMessage,
            emptySystemImage: "message.fill",
            emptyTitle: query.isEmpty ? "尚無訊息平台" : "找不到符合的平台",
            emptyMessage: query.isEmpty
                ? "這個閘道還沒有設定任何聊天平台。"
                : "試試其他關鍵字，或清除搜尋條件。",
            onRetry: { Task { await store.load() } }
        ) {
            platformList
        }
    }

    private var platformList: some View {
        List {
            Section {
                ForEach(filtered) { platform in
                    Button {
                        selected = platform
                    } label: {
                        MessagingPlatformRow(platform: platform)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(
                        EdgeInsets(
                            top: Metrics.space2,
                            leading: Metrics.space4,
                            bottom: Metrics.space2,
                            trailing: Metrics.space4
                        )
                    )
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button {
                            Task { await store.setEnabled(platform, enabled: !platform.enabled) }
                        } label: {
                            Label(
                                platform.enabled ? "停用" : "啟用",
                                systemImage: platform.enabled ? "pause.circle" : "play.circle"
                            )
                        }
                        .tint(platform.enabled ? Palette.warning : Primitive.blue)
                    }
                }
            } header: {
                Text("已設定的平台")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.textTertiary)
                    .textCase(.uppercase)
                    .tracking(0.6)
            }

            if !store.available.isEmpty {
                Section {
                    ForEach(store.available) { platform in
                        Button {
                            Task { await store.installFromCatalog(platform) }
                        } label: {
                            SettingsRow(
                                systemImage: "plus.circle",
                                title: platform.name,
                                subtitle: platform.details,
                                tint: Palette.textTertiary
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(store.busyCatalogID == platform.id)
                    }
                } header: {
                    Text("可以加上的平台")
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

    private var filtered: [AutoPlatform] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return store.platforms }
        return store.platforms.filter {
            $0.name.lowercased().contains(trimmed)
                || $0.details.lowercased().contains(trimmed)
                || $0.id.lowercased().contains(trimmed)
        }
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

// MARK: - Row

/// One platform: its state, its home channel and what it still needs.
struct MessagingPlatformRow: View {
    var platform: AutoPlatform

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IconTile(
                systemImage: icon,
                colors: [tint, tint.opacity(0.6)],
                size: 34
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(platform.name)
                        .font(Typo.body.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                    StatusChip(text: platform.stateLabel, kind: platform.stateChipKind)
                    Spacer(minLength: 4)
                    if platform.enabled {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(Primitive.greenDeep)
                            .accessibilityLabel("已啟用")
                    }
                }

                if !platform.details.isEmpty {
                    Text(platform.details)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    TagPill(text: platform.homeChannelLabel, systemImage: "bubble.left")
                    if platform.relayExclusive {
                        TagPill(text: "由共用機器人服務", systemImage: "link")
                    } else if platform.relayFronted {
                        TagPill(text: "共用機器人", systemImage: "link")
                    }
                    let missing = platform.envVars.filter { $0.required && !$0.isSet }.count
                    if missing > 0 {
                        TagPill(
                            text: "還缺 \(missing) 項設定",
                            systemImage: "exclamationmark.triangle",
                            tint: Palette.warning
                        )
                    }
                }
            }
        }
        .contentShape(Rectangle())
    }

    private var icon: String {
        switch platform.id.lowercased() {
        case "telegram": return "paperplane.fill"
        case "discord": return "gamecontroller.fill"
        case "whatsapp": return "phone.bubble.fill"
        case "weixin", "wechat": return "message.fill"
        case "slack": return "number"
        default: return "message.fill"
        }
    }

    private var tint: Color {
        switch platform.id.lowercased() {
        case "telegram": return Primitive.cyan
        case "discord": return Primitive.violet
        case "whatsapp": return Primitive.greenDeep
        case "weixin", "wechat": return Primitive.greenDeep
        case "slack": return Primitive.pink
        default: return Primitive.blue
        }
    }
}

// MARK: - Detail

/// One platform in full: its switch, its credentials, its pairing requests and
/// the accounts linked to the shared bot.
struct MessagingPlatformDetailView: View {

    let platform: AutoPlatform
    let store: MessagingStore

    @Environment(\.dismiss) private var dismiss

    @State private var values: [String: String] = [:]
    @State private var clearing: Set<String> = []
    @State private var isSaving = false
    @State private var showsQuickSetup = false

    var body: some View {
        NavigationStack {
            Form {
                state
                credentials
                pairing
                relay
            }
            .scrollContentBackground(.hidden)
            .background { Palette.canvas.ignoresSafeArea() }
            .navigationTitle(platform.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) { saveBar }
            .sheet(isPresented: $showsQuickSetup) {
                TelegramQuickSetupView(platformName: platform.name) { _ in
                    // The gateway took the bot; the platform list has to show
                    // the new state.
                    Task { await store.load() }
                }
            }
        }
    }

    // MARK: Sections

    private var state: some View {
        Section {
            HStack {
                Text("狀態")
                Spacer()
                StatusChip(text: platform.stateLabel, kind: platform.stateChipKind)
            }

            if !platform.details.isEmpty {
                Text(platform.details)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
            }

            Toggle("啟用這個平台", isOn: Binding(
                get: { platform.enabled },
                set: { newValue in Task { await store.setEnabled(platform, enabled: newValue) } }
            ))

            // Telegram can be set up from here: the pairing service makes the
            // bot, so there is no BotFather to find by hand. The desktop's
            // sheet does the same (apps/desktop/src/app/messaging/telegram-qr-setup.tsx).
            if platform.id.lowercased() == "telegram" {
                Button {
                    showsQuickSetup = true
                } label: {
                    HStack {
                        Text("快速設定（掃 QR 建立機器人）")
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            }

            Button {
                Task { await store.test(platform) }
            } label: {
                HStack {
                    Text("測試連線")
                    Spacer()
                    if store.busyPlatformID == platform.id {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            .disabled(store.busyPlatformID == platform.id)

            if let result = store.testResults[platform.id] {
                InlineBanner(
                    kind: result.ok ? .success : .error,
                    title: result.ok ? "連線測試成功" : "連線測試失敗",
                    message: result.message.isEmpty ? nil : result.message
                )
            }

            if let error = platform.errorMessage, !error.isEmpty {
                InlineBanner(kind: .error, title: "錯誤", message: error)
            } else if let code = platform.errorCode, !code.isEmpty {
                InlineBanner(kind: .error, title: "錯誤", message: code)
            }

            if platform.disabledByRelay {
                InlineBanner(
                    kind: .info,
                    title: "由共用機器人管理",
                    message: "這個平台已由共用機器人接管，直接啟用不會生效。"
                )
            }
        } header: {
            Text("連線")
        }
    }

    private var credentials: some View {
        Section {
            if platform.envVars.isEmpty {
                Text("這個平台不需要設定環境變數。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(platform.envVars) { field in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(field.key)
                                .font(Typo.monoSmall)
                                .foregroundStyle(Palette.textPrimary)
                            if field.required {
                                TagPill(text: "必要", tint: Palette.warning)
                            }
                            Spacer()
                            if field.isSet {
                                TagPill(text: "已設定", systemImage: "checkmark", tint: Primitive.greenDeep)
                            }
                        }
                        if !field.details.isEmpty {
                            Text(field.details)
                                .font(Typo.micro)
                                .foregroundStyle(Palette.textTertiary)
                        }
                        TextField("輸入值", text: Binding(
                            get: { values[field.key] ?? "" },
                            set: { values[field.key] = $0 }
                        ))
                        .font(Typo.field)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        if field.isSet {
                            Toggle("清除這個值", isOn: Binding(
                                get: { clearing.contains(field.key) },
                                set: { newValue in
                                    if newValue {
                                        clearing.insert(field.key)
                                        values[field.key] = ""
                                    } else {
                                        clearing.remove(field.key)
                                    }
                                }
                            ))
                            .font(Typo.meta)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        } header: {
            Text("憑證")
        }
    }

    private var pairing: some View {
        Section {
            if pending.isEmpty && approved.isEmpty {
                Text("沒有任何人要求連線。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(pending) { user in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.displayName)
                                .font(Typo.body)
                                .foregroundStyle(Palette.textPrimary)
                            Text("等待允許" + ageLabel(user))
                                .font(Typo.micro)
                                .foregroundStyle(Palette.textTertiary)
                        }
                        Spacer()
                        Button("允許") {
                            Task { await store.approve(user) }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }

                ForEach(approved) { user in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.displayName)
                                .font(Typo.body)
                                .foregroundStyle(Palette.textPrimary)
                            Text("已允許")
                                .font(Typo.micro)
                                .foregroundStyle(Palette.textTertiary)
                        }
                        Spacer()
                        Button("撤回", role: .destructive) {
                            Task { await store.revoke(user) }
                        }
                        .controlSize(.small)
                    }
                }
            }
        } header: {
            Text("配對")
        }
    }

    private var relay: some View {
        Section {
            if relayPlatform == nil {
                Text("這個平台沒有使用共用機器人。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(relayPlatform?.accounts ?? []) { account in
                    HStack {
                        InitialsAvatar(
                            name: account.label,
                            size: 28,
                            seed: UInt64(abs(account.platformUserID.hashValue))
                        )
                        Text(account.label)
                            .font(Typo.body)
                            .foregroundStyle(Palette.textPrimary)
                        Spacer()
                        Button("解除", role: .destructive) {
                            Task { await store.unlink(platform: platform.id, account: account) }
                        }
                        .controlSize(.small)
                    }
                }

                Button {
                    Task { await store.requestRelayCode(platform: platform.id) }
                } label: {
                    HStack {
                        Text("產生連結碼")
                        Spacer()
                        if store.busyPlatformID == platform.id {
                            ProgressView().controlSize(.small)
                        }
                    }
                }

                if let code = store.relayCodes[platform.id] {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("把這段指令傳給機器人完成連結")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textSecondary)
                        CodeBlock(code: code.command.isEmpty ? code.code : code.command, language: nil)
                        if let expiry = code.expiresAt {
                            Text("有效期至 \(AutoClock.stamp(expiry))")
                                .font(Typo.micro)
                                .foregroundStyle(Palette.textTertiary)
                        }
                    }
                }
            }
        } header: {
            Text("共用機器人")
        }
    }

    // MARK: - Save

    private var saveBar: some View {
        PrimaryButton(
            title: isSaving ? "儲存中" : "儲存憑證",
            systemImage: "checkmark",
            isLoading: isSaving,
            isEnabled: !values.isEmpty || !clearing.isEmpty,
            action: { save() }
        )
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, Metrics.space2)
        .background {
            Rectangle()
                .fill(Palette.stage)
                .ignoresSafeArea(edges: .bottom)
                .shadow(color: .black.opacity(0.08), radius: 8, y: -2)
        }
    }

    private func save() {
        let payload = values.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !payload.isEmpty || !clearing.isEmpty else { return }
        isSaving = true
        Task {
            await store.save(
                platform: platform,
                env: payload,
                clearEnv: Array(clearing),
                enabled: nil
            )
            isSaving = false
        }
    }

    // MARK: - Data

    private var pending: [AutoPairingUser] {
        store.pendingPairing.filter { $0.platform.lowercased() == platform.id.lowercased() }
    }

    private var approved: [AutoPairingUser] {
        store.approvedPairing.filter { $0.platform.lowercased() == platform.id.lowercased() }
    }

    private var relayPlatform: AutoRelayPlatform? {
        store.relay.first { $0.platform.lowercased() == platform.id.lowercased() }
    }

    private func ageLabel(_ user: AutoPairingUser) -> String {
        guard let minutes = user.ageMinutes else { return "" }
        return minutes < 60 ? "（\(minutes) 分鐘前）" : "（\(minutes / 60) 小時前）"
    }
}
