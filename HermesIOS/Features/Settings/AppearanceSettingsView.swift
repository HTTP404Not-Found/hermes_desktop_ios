import SwiftUI

/// The appearance screen.
///
/// Everything here is a phone-local preference: the desktop's own skin
/// catalogue and its interface chrome (title bar, tab strip, tray) have no
/// iOS equivalent, so the list keeps the eight brand accents, the colour
/// scheme, the ambient wash and the type size.
struct AppearanceSettingsView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        List {
            accentSection
            themeSection
            canvasSection
            reactionsSection
            reasoningSection
            timelineSection
            textSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("外觀")
    }

    // MARK: - Accent

    private var accentSection: some View {
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 12)], spacing: 12) {
                ForEach(AccentOption.all) { option in
                    accentSwatch(option)
                }
            }
            .padding(.vertical, 8)
        } header: {
            SettingsSectionLabel(title: "強調色")
        } footer: {
            Text("強調色決定選取狀態、連結與按鈕的顏色。")
        }
    }

    private func accentSwatch(_ option: AccentOption) -> some View {
        Button {
            settings.accentID = option.id
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: Metrics.radiusSurface, style: .continuous)
                        .fill(option.fill)
                        .frame(width: 44, height: 44)
                    if settings.accentID == option.id {
                        Image(systemName: "checkmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(option.onFill)
                    }
                }
                Text(option.name)
                    .font(Typo.micro)
                    .foregroundStyle(
                        settings.accentID == option.id ? Palette.textPrimary : Palette.textTertiary
                    )
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(option.name)強調色")
        .accessibilityAddTraits(settings.accentID == option.id ? [.isSelected] : [])
    }

    // MARK: - Theme

    private var themeSection: some View {
        Section {
            Picker("外觀", selection: Binding(
                get: { settings.colorScheme },
                set: { settings.colorScheme = $0 }
            )) {
                ForEach(AppSettings.ColorSchemePreference.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)
        } header: {
            SettingsSectionLabel(title: "主題")
        } footer: {
            Text("「跟隨系統」會隨著 iOS 的深淺色設定切換。")
        }
    }

    // MARK: - Canvas

    private var canvasSection: some View {
        Section {
            Toggle("環境光暈", isOn: Binding(
                get: { settings.ambientCanvasEnabled },
                set: { settings.ambientCanvasEnabled = $0 }
            ))
        } header: {
            SettingsSectionLabel(title: "畫面")
        } footer: {
            Text("在內容後方畫一層柔和的強調色光暈。關閉後可省下一些耗電。")
        }
    }

    // MARK: - Reactions

    private var reactionsSection: some View {
        Section {
            Toggle("訊息回應", isOn: Binding(
                get: { settings.reactionsEnabled },
                set: { settings.reactionsEnabled = $0 }
            ))
        } header: {
            SettingsSectionLabel(title: "訊息")
        } footer: {
            Text("iMessage 風格的表情回應 — 你可以給訊息加回應，Hermes 也能回應你的訊息。")
        }
    }

    private var reasoningSection: some View {
        Section {
            Toggle("顯示推理區塊", isOn: Binding(
                get: { settings.showReasoning },
                set: { settings.showReasoning = $0 }
            ))
        } header: {
            SettingsSectionLabel(title: "訊息")
        } footer: {
            Text("回答過程中的推理摘要（「思考過程」區塊）。關閉後推理仍會記錄，只是不顯示。")
        }
    }

    private var timelineSection: some View {
        Section {
            Toggle("顯示時間軸軌", isOn: Binding(
                get: { settings.showTimelineRail },
                set: { settings.showTimelineRail = $0 }
            ))
        } header: {
            SettingsSectionLabel(title: "畫面")
        } footer: {
            Text("對話右側邊緣的導覽列（時間軸軌），點一下可跳轉到該則訊息。關閉後不再顯示。")
        }
    }


    // MARK: - Text

    private var textSection: some View {
        Section {
            Picker("字級", selection: Binding(
                get: { settings.textSize },
                set: { settings.textSize = $0 }
            )) {
                ForEach(AppSettings.TextSize.allCases) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)

            // The desktop's chat/UI face picker (chat-font-setting.tsx); the
            // phone offers the faces it can actually draw (G5).
            Picker("字型", selection: Binding(
                get: { ChatFontStore.shared.family },
                set: { ChatFontStore.shared.family = $0 }
            )) {
                ForEach(ChatFontStore.options, id: \.id) { option in
                    Text(option.label).tag(option.id)
                }
            }

            Toggle("觸覺回饋", isOn: Binding(
                get: { settings.hapticsEnabled },
                set: { settings.hapticsEnabled = $0 }
            ))
        } header: {
            SettingsSectionLabel(title: "文字與回饋")
        } footer: {
            Text("系統的「顯示與縮放」與動態字級仍然生效。")
        }
    }
}
