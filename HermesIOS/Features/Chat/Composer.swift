import SwiftUI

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
    /// The "/" palette's entries, fetched from the gateway.
    var slashEntries: [SlashCommandEntry]?
    var isSlashLoading: Bool = false

    @Environment(HermesStore.self) private var store
    @FocusState private var isFocused: Bool
    @State private var showAttachments = false

    var body: some View {
        VStack(spacing: 8) {
            if isDictating {
                listeningBanner
            }
            if showsSlashPalette {
                slashPalette
                    .transition(.move(edge: .bottom).combined(with: .opacity))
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

    private var card: some View {
        HStack(alignment: .bottom, spacing: 8) {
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
            AttachmentSheet()
                .presentationDetents([.medium, .large])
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
    }

    private func send() {
        guard canSend else { return }
        onSend(text)
    }
}

// MARK: - Attachments

struct AttachmentSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    AttachmentRow(systemImage: "doc.fill", title: "檔案", subtitle: "從伺服器工作區挑選檔案")
                    AttachmentRow(systemImage: "photo.fill", title: "圖片", subtitle: "從相簿加入圖片")
                    AttachmentRow(systemImage: "camera.fill", title: "拍照", subtitle: "以相機拍一張")
                    AttachmentRow(systemImage: "terminal.fill", title: "終端機輸出", subtitle: "貼上終端機的輸出")
                } header: {
                    Text("附加內容")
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
