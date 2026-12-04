import SwiftUI
import UIKit

/// The webhook receiver and its subscriptions.
///
/// The desktop's page has a receiver card at the top and the subscription
/// list under it; a phone keeps the same two pieces, with the create form in
/// a sheet and the one-time secret shown only once, right after it is made.
struct WebhooksView: View {

    @Environment(AppSettings.self) private var settings

    @State private var store = WebhooksStore()
    @State private var showsEditor = false
    @State private var deleteTarget: AutoWebhook?
    @State private var notice: String?

    var body: some View {
        ZStack {
            Palette.canvas.ignoresSafeArea()
            content
        }
        .navigationTitle("Webhooks")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await store.load() }
        .task {
            await store.configure(with: settings)
            await store.load()
        }
        .toolbar { toolbar }
        .sheet(isPresented: $showsEditor) {
            WebhookEditorView(store: store)
        }
        .alert("訂閱已建立", isPresented: secretBinding) {
            Button("複製密鑰") { copySecret() }
            Button("好") { store.clearRevealedSecret() }
        } message: {
            Text("這是唯一一次顯示密鑰。\(store.revealedSecret ?? "")")
        }
        .confirmationDialog(
            "刪除這個訂閱？",
            isPresented: deleteBinding,
            titleVisibility: .visible
        ) {
            Button("刪除", role: .destructive) { commitDelete() }
            Button("取消", role: .cancel) { deleteTarget = nil }
        } message: {
            Text("外部系統打到這個位址的事件將不再被接收。")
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
            isEmpty: (store.state?.subscriptions.isEmpty ?? true),
            errorMessage: store.errorMessage,
            emptySystemImage: "arrow.triangle.branch",
            emptyTitle: "尚無 Webhook 訂閱",
            emptyMessage: "建立一個訂閱，讓外部事件可以喚醒代理。",
            onRetry: { Task { await store.load() } }
        ) {
            List {
                Section {
                    receiverCard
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
                }

                Section {
                    ForEach(store.state?.subscriptions ?? []) { subscription in
                        row(subscription)
                    }
                } header: {
                    Text("訂閱")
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
    }

    private var receiverCard: some View {
        SurfaceCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                SectionHeader(title: "接收器", subtitle: nil) {
                    StatusChip(
                        text: (store.state?.enabled ?? false) ? "已啟用" : "已停用",
                        kind: (store.state?.enabled ?? false) ? .running : .empty
                    )
                }

                if let baseURL = store.state?.baseURL, !baseURL.isEmpty {
                    AutoFactRow(key: "位址", value: baseURL, mono: true)
                }

                if store.state?.enabled != true {
                    InlineBanner(
                        kind: .info,
                        title: "接收器尚未啟用",
                        message: "啟用後外部系統才能把事件送進來。"
                    )
                    SecondaryButton(
                        title: "啟用接收器",
                        systemImage: "power",
                        action: { Task { await store.enable() } }
                    )
                }
            }
        }
    }

    private func row(_ subscription: AutoWebhook) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(subscription.name)
                    .font(Typo.body.weight(.semibold))
                    .foregroundStyle(Palette.textPrimary)
                Spacer(minLength: 4)
                Toggle("", isOn: Binding(
                    get: { subscription.enabled },
                    set: { newValue in Task { await store.setEnabled(subscription, enabled: newValue) } }
                ))
                .labelsHidden()
                .disabled(store.busyName == subscription.name)
            }

            if !subscription.details.isEmpty {
                Text(subscription.details)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                TagPill(text: subscription.deliverLabel, systemImage: "paperplane")
                if !subscription.events.isEmpty {
                    TagPill(text: subscription.events.joined(separator: "、"), systemImage: "bolt")
                }
                if subscription.secretSet {
                    TagPill(text: "已設定密鑰", systemImage: "key", tint: Primitive.greenDeep)
                }
            }

            if let url = subscription.url, !url.isEmpty {
                Text(url)
                    .font(Typo.monoSmall)
                    .foregroundStyle(Palette.textTertiary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                deleteTarget = subscription
            } label: {
                Label("刪除", systemImage: "trash")
            }
        }
        .contextMenu {
            Button(role: .destructive) {
                deleteTarget = subscription
            } label: {
                Label("刪除", systemImage: "trash")
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                showsEditor = true
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("新增訂閱")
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

    // MARK: - Actions

    private var secretBinding: Binding<Bool> {
        Binding(
            get: { store.revealedSecret != nil },
            set: { if !$0 { store.clearRevealedSecret() } }
        )
    }

    private var deleteBinding: Binding<Bool> {
        Binding(
            get: { deleteTarget != nil },
            set: { if !$0 { deleteTarget = nil } }
        )
    }

    private func commitDelete() {
        guard let subscription = deleteTarget else { return }
        deleteTarget = nil
        Task { await store.delete(subscription) }
    }

    private func copySecret() {
        guard let secret = store.revealedSecret else { return }
        UIPasteboard.general.string = secret
        store.clearRevealedSecret()
    }
}

// MARK: - Editor

/// The form that creates a subscription.
///
/// The gateway refuses a duplicate name and a delivery target of "log"
/// together with "deliver only", so both are checked here before the write.
struct WebhookEditorView: View {

    let store: WebhooksStore

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var details = ""
    @State private var events = ""
    @State private var prompt = ""
    @State private var deliver = "log"
    @State private var deliverOnly = false
    @State private var signature = "generic"
    @State private var isSaving = false
    @State private var errorMessage: String?

    private let deliverOptions = ["log", "telegram", "discord", "slack", "email", "github_comment"]
    private let signatureOptions = ["generic", "github", "gitlab", "linear"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名稱（小寫、只能用英數與 - _）", text: $name)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("說明", text: $details, axis: .vertical)
                        .lineLimit(1...4)
                } header: {
                    Text("基本")
                }

                Section {
                    TextField("事件，例如 push, issue", text: $events)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("要交給代理的指示", text: $prompt, axis: .vertical)
                        .lineLimit(2...6)
                } header: {
                    Text("事件與指示")
                }

                Section {
                    Picker("結果去向", selection: $deliver) {
                        ForEach(deliverOptions, id: \.self) { option in
                            Text(option).tag(option)
                        }
                    }
                    Picker("簽章方式", selection: $signature) {
                        ForEach(signatureOptions, id: \.self) { option in
                            Text(option).tag(option)
                        }
                    }
                    Toggle("只送出結果，不再呼叫代理", isOn: $deliverOnly)

                    if deliverOnly && deliver == "log" {
                        Label("只送出結果時必須選擇一個真正的目的地", systemImage: "exclamationmark.triangle.fill")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.danger)
                    }
                } header: {
                    Text("投遞")
                }

                if let errorMessage {
                    Section {
                        InlineBanner(kind: .error, title: "無法建立", message: errorMessage)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background { Palette.canvas.ignoresSafeArea() }
            .navigationTitle("新增訂閱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("建立") { save() }
                        .fontWeight(.semibold)
                        .disabled(isSaving || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func save() {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmedName.isEmpty else { return }
        guard !(deliverOnly && deliver == "log") else {
            errorMessage = "只送出結果時，必須選擇一個真正的目的地。"
            return
        }

        var body: [String: HermesValue] = [
            "name": .string(trimmedName),
            "deliver": .string(deliver),
            "signature": .string(signature),
        ]
        if !details.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["description"] = .string(details.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let eventList = events
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !eventList.isEmpty {
            body["events"] = .array(eventList.map { .string($0) })
        }
        if !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["prompt"] = .string(prompt.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if deliverOnly {
            body["deliver_only"] = .bool(true)
        }

        isSaving = true
        Task {
            let ok = await store.create(body)
            isSaving = false
            if ok {
                dismiss()
            } else {
                errorMessage = store.errorMessage
            }
        }
    }
}
