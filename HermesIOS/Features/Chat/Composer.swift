import PhotosUI
import SwiftUI
import UIKit

/// The docked composer: the prompt field, attachments, voice, and the model row
/// the desktop keeps under the card.
struct Composer: View {
    @Binding var text: String
    var isStreaming: Bool
    var isDictating: Bool
    var accent: Color = Primitive.blue
    var onSend: (String) -> Void
    var onStop: () -> Void
    var onDictate: () -> Void
    /// Starts a new conversation.
    var onNewSession: () -> Void = {}
    /// The "/" palette's entries, fetched from the gateway.
    var slashEntries: [SlashCommandEntry]?
    var isSlashLoading: Bool = false

    @Environment(HermesStore.self) private var store
    @FocusState private var isFocused: Bool
    // Every picker is presented from here, one layer at a time: a sheet shown
    // from inside another sheet does not take taps on its rows.
    @State private var showAttachments = false
    @State private var showFilePicker = false
    @State private var showTerminalPaste = false
    @State private var showCamera = false
    // The queue panel: the messages waiting behind the running turn.
    @State private var showQueueSheet = false
    // The queued row the composer took back, so the strip can say so.
    @State private var queueEditingID: String?

    var body: some View {
        VStack(spacing: 8) {
            if isDictating {
                listeningBanner
            }
            if showsSlashPalette {
                slashPalette
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if !store.pendingImages.isEmpty || !store.pendingFiles.isEmpty {
                pendingAttachments
            }
            if !store.queuedPrompts.isEmpty {
                queueStrip
            }
            card
            modelRow
        }
        .animation(.easeInOut(duration: 0.18), value: showsSlashPalette)
        .padding(.horizontal, Metrics.gutter)
        .padding(.bottom, 6)
        .background {
            // The desktop flattens the composer onto the canvas so the
            // transcript never shows through it.
            Palette.canvas.opacity(0.94).ignoresSafeArea(edges: .bottom)
        }
        .sheet(isPresented: $showQueueSheet) {
            ComposerQueueSheet { entry in
                queueEditingID = entry.id
            }
            // The desktop keeps the queue in the status stack above the
            // composer (composer/index.tsx:1459-1471); on a phone the panel
            // is a sheet, so it wants a medium detent over the composer.
            .presentationDetents([.medium, .large])
        }
    }

    /// The queued turn, next to the input.
    ///
    /// The desktop shows the head queued prompt above the composer card
    /// (apps/desktop/src/app/chat/composer/portal/portal-composer.tsx:116-143)
    /// under the label queuedForRun ("已排隊 · 本輪結束後傳送",
    /// apps/desktop/src/i18n/portal-composer-copy.ts:263), and the whole list
    /// in the status stack above the composer
    /// (apps/desktop/src/app/chat/composer/index.tsx:1459-1471). The phone
    /// puts the list in a sheet, so this strip is the way into it.
    private var queueStrip: some View {
        Button {
            showQueueSheet = true
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Image(systemName: "tray.full")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                    Text("已排隊 · 本輪結束後傳送")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.textSecondary)
                    Spacer(minLength: 8)
                    // The desktop section label: "N 個排隊中"
                    // (i18n/zh-hant_chat.ts:146).
                    Text("\(store.queuedPrompts.count) 個排隊中")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.textTertiary)
                }
                if queueEditingID != nil {
                    // The phone can bring the text back but not replace the
                    // queued copy (the gateway FIFO keeps it), so the user
                    // has to know the words will run twice.
                    Text("已帶回輸入框；閘道器裡排隊的那一份仍會在回合結束後送出。")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .fill(Palette.sunken)
            }
            .overlay {
                RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                    .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
            }
            .contentShape(RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("開啟佇列面板")
    }

    // MARK: - Pieces

    /// The palette opens when the prompt starts with a slash, the way the
    /// desktop opens it. The draft is read from the store rather than from the
    /// binding: a binding alone does not make this view observe the text, and
    /// the palette stayed closed while the field showed the slash.
    private var showsSlashPalette: Bool {
        let trimmed = store.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("/") && !trimmed.contains(" ")
    }

    private var slashPalette: some View {
        SlashCommandPalette(
            entries: slashEntries,
            isLoading: isSlashLoading,
            onInsertChip: { entry in
                // The chip is the whole token: the palette's rows are the
                // command names themselves.
                text = entry.token
            },
            onInsertToken: { token in
                text = token
            },
            onRun: { entry in
                text = ""
                onSend(entry.token)
            }
        )
        .frame(maxHeight: 320)
        .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusPanel, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusPanel, style: .continuous)
                .strokeBorder(Palette.separator, lineWidth: Metrics.hairline)
        }
        .shadow(color: .black.opacity(0.22), radius: 18, y: 6)
    }

    /// What the user has attached to the next message.
    private var pendingAttachments: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.pendingImages) { image in
                    ZStack(alignment: .topTrailing) {
                        if let thumbnail = UIImage(data: image.thumbnail) {
                            Image(uiImage: thumbnail)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous))
                        }
                        Button {
                            store.removePendingImage(image.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(.white, Color.black.opacity(0.6))
                                // A 16 pt glyph is not a touch target; the
                                // corner of the thumbnail is.
                                .frame(width: 44, height: 44, alignment: .topTrailing)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除圖片")
                    }
                }
                ForEach(store.pendingFiles, id: \.self) { path in
                    HStack(spacing: 6) {
                        Image(systemName: "doc")
                        Text(MediaTags.name(of: path))
                            .lineLimit(1)
                        Button {
                            store.removePendingFile(path)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("移除檔案")
                    }
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
                    .padding(.leading, 9)
                    .padding(.trailing, 2)
                    .padding(.vertical, 2)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .fill(Palette.fill8)
                    }
                }
            }
        }
    }

    private var card: some View {
        HStack(alignment: .bottom, spacing: 8) {
            // A new page, next to the input — the desktop keeps the same action
            // at the top of its sidebar.
            Button(action: onNewSession) {
                Image(systemName: "square.and.pencil")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Palette.textTertiary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .disabled(isStreaming)
            .opacity(isStreaming ? Metrics.disabledOpacity : 1)
            .accessibilityLabel("新增對話")

            Button {
                showAttachments = true
            } label: {
                Image(systemName: "paperclip")
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(Palette.textTertiary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("附加檔案")

            // A Chinese keyboard has no "/" key, so the composer offers one.
            // It writes the draft straight into the store: the binding alone
            // does not make this view observe the change.
            Button {
                let current = store.draft
                store.draft = current.hasPrefix("/") ? current : "/" + current
            } label: {
                Text("/")
                    .font(Typo.monoTitle)
                    .foregroundStyle(Palette.textTertiary)
                    .frame(width: 22, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("指令")

            TextField("說些什麼…", text: $text, axis: .vertical)
                .font(Typo.field)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1...8)
                .focused($isFocused)
                .submitLabel(.send)
                .onSubmit(send)
                // The binding alone does not make this view observe the text:
                // the field updates its own display, and the view never
                // re-rendered, so the "/" palette never opened. Reading the
                // value here is what registers the dependency.
                .onChange(of: text) { _, _ in }
                .padding(.vertical, 8)

            if isStreaming {
                Button(action: onStop) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background {
                            Circle().fill(Palette.danger)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("停止")

                // The desktop's busy Send becomes a queue action whenever the
                // composer holds a payload
                // (apps/desktop/src/app/chat/composer/busy-submit-state.ts:44-49):
                // the message waits for the running turn instead of being
                // dropped. The stop control stays next to it.
                if canSend {
                    Button(action: send) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background {
                                Circle().fill(accent)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("排入佇列")
                }
            } else {
                Button(action: onDictate) {
                    Image(systemName: isDictating ? "waveform" : "mic.fill")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(isDictating ? Color.white : Palette.textTertiary)
                        .frame(width: 36, height: 36)
                        .background {
                            Circle().fill(isDictating ? accent : Palette.fill8)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("語音輸入")

                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background {
                            Circle().fill(canSend ? accent : Palette.separatorStrong)
                        }
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .accessibilityLabel("送出")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusPanel, style: .continuous)
                .fill(Palette.stage)
        }
        .overlay {
            RoundedRectangle(cornerRadius: Metrics.radiusPanel, style: .continuous)
                .strokeBorder(isFocused ? accent.opacity(0.55) : Palette.separator, lineWidth: Metrics.hairline)
        }
        .sheet(isPresented: $showAttachments) {
            AttachmentSheet(
                // Only if this sheet has not been opened again in the meantime.
                onFiles: { if !showAttachments { showFilePicker = true } },
                onTerminal: { if !showAttachments { showTerminalPaste = true } },
                onCamera: { if !showAttachments { showCamera = true } }
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showFilePicker) {
            WorkspaceFilePicker { path in
                store.addPendingFile(path)
            }
        }
        .sheet(isPresented: $showTerminalPaste) {
            TerminalPasteSheet { output in
                let block = "```\n\(output.trimmingCharacters(in: .newlines))\n```"
                store.draft = store.draft.isEmpty ? block : store.draft + "\n" + block
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                if let pending = ImageDownscale.prepare(image) {
                    store.addPendingImage(pending)
                }
            }
            .ignoresSafeArea()
        }
    }

    private var modelRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "cube.transparent")
                .font(.system(size: 10))
            Text("Hermes")
                .font(Typo.micro)
            Spacer(minLength: 0)
            if !text.isEmpty {
                Text("\(text.count) 字元")
                    .font(Typo.monoSmall)
                    .foregroundStyle(Palette.textTertiary)
            }
        }
        .foregroundStyle(Palette.textTertiary)
        .padding(.horizontal, 4)
    }

    private var listeningBanner: some View {
        HStack(spacing: 9) {
            PulseBars(tint: accent)
            Text("正在聆聽…")
                .font(Typo.meta)
                .foregroundStyle(Palette.textSecondary)
            Spacer(minLength: 0)
            Button("停止") {
                onDictate()
            }
            .font(Typo.meta).fontWeight(.semibold)
            .foregroundStyle(Palette.danger)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(accent.opacity(0.10))
        }
    }

    // MARK: - Actions

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !store.pendingImages.isEmpty
            || !store.pendingFiles.isEmpty
    }

    private func send() {
        guard canSend else { return }
        onSend(text)
    }
}

// MARK: - Attachments

struct AttachmentSheet: View {
    /// What the composer opens once this sheet has closed.
    var onFiles: () -> Void
    var onTerminal: () -> Void
    var onCamera: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(HermesStore.self) private var store

    @State private var photoItem: PhotosPickerItem?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        AttachmentRow(systemImage: "photo.fill", title: "圖片", subtitle: "從相簿加入圖片")
                    }
                    if CameraPicker.isAvailable {
                        Button {
                            leave { onCamera() }
                        } label: {
                            AttachmentRow(systemImage: "camera.fill", title: "拍照", subtitle: "以相機拍一張")
                        }
                        .buttonStyle(.plain)
                    }
                    Button {
                        leave { onFiles() }
                    } label: {
                        AttachmentRow(systemImage: "doc.fill", title: "檔案", subtitle: "從伺服器工作區挑選檔案")
                    }
                    .buttonStyle(.plain)
                    Button {
                        leave { onTerminal() }
                    } label: {
                        AttachmentRow(systemImage: "terminal.fill", title: "終端機輸出", subtitle: "貼上終端機的輸出")
                    }
                    .buttonStyle(.plain)
                } header: {
                    Text("附加內容")
                } footer: {
                    Text("圖片與檔案會在送出訊息時一併傳給代理。")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(Typo.meta)
                            .foregroundStyle(Palette.badgeRed)
                    }
                }
            }
            .navigationTitle("附加")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("關閉") { dismiss() }
                }
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                let image = await ImageDownscale.prepare(item)
                add(image)
            }
        }
    }

    private func add(_ image: PendingImage?) {
        photoItem = nil
        guard let image else {
            errorMessage = "這個圖片無法讀取，或檔案太大。"
            return
        }
        errorMessage = nil
        store.addPendingImage(image)
        dismiss()
    }

    /// Close this sheet, then let the composer open the next one.
    private func leave(_ then: @escaping () -> Void) {
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(400))
            then()
        }
    }
}

private struct AttachmentRow: View {
    var systemImage: String
    var title: String
    var subtitle: String

    var body: some View {
        SettingsRow(systemImage: systemImage, title: title, subtitle: subtitle) {
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.textTertiary)
        }
    }
}
