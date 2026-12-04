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

    @FocusState private var isFocused: Bool
    @State private var showAttachments = false

    var body: some View {
        VStack(spacing: 8) {
            if isDictating {
                listeningBanner
            }
            card
            modelRow
        }
        .padding(.horizontal, Metrics.gutter)
        .padding(.bottom, 6)
        .background {
            // The desktop flattens the composer onto the canvas so the
            // transcript never shows through it.
            Palette.canvas.opacity(0.94).ignoresSafeArea(edges: .bottom)
        }
    }

    // MARK: - Pieces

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

            TextField("說些什麼…", text: $text, axis: .vertical)
                .font(Typo.field)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(1...8)
                .focused($isFocused)
                .submitLabel(.send)
                .onSubmit(send)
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
