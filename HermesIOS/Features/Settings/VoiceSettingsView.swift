import SwiftUI

/// The voice screen — the desktop's "Voice" page.
///
/// The phone brings its own speech stack: Apple's recognizer for dictation
/// and the system voices for reading a reply aloud. The gateway's own
/// backends stay available for the parts a phone cannot do on its own.
struct VoiceSettingsView: View {
    @Environment(AppSettings.self) private var settings

    @State private var config = SettingsStore()

    var body: some View {
        List {
            conversationSection
            transcriptionSection
            speechSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("語音")
        .task {
            await config.configure(with: settings)
            await config.load()
        }
        .refreshable { await config.load() }
    }

    // MARK: - Conversation

    private var conversationSection: some View {
        Section {
            Toggle("語音模式", isOn: Binding(
                get: { settings.voiceModeEnabled },
                set: { settings.voiceModeEnabled = $0 }
            ))

            SettingsConfigField(
                store: config,
                path: "voice.voice_chat_mode",
                title: "對話模式",
                subtitle: "後端的語音對話模式",
                emptyOption: "（沿用後端預設）",
                options: Self.voiceChatModes
            )

            SettingsConfigField(
                store: config,
                path: "voice.max_recording_seconds",
                title: "最長錄音",
                subtitle: "秒",
                placeholder: "120"
            )

            SettingsConfigField(
                store: config,
                path: "voice.client_direct",
                title: "裝置端直接連線",
                subtitle: "讓後端把音訊直接送給語音供應商"
            )
        } header: {
            SettingsSectionLabel(title: "語音對話")
        } footer: {
            Text("iPhone 上的語音輸入使用系統的語音辨識，不需要後端的供應商。chained：語音轉文字 → Hermes → 文字轉語音，使用下方的提供方。gpt-live：由全雙工 OpenAI 語音模型（gpt-live-1）負責聆聽與說話，並將每個實際請求交給 Hermes——由你選擇的任意模型使用完整工具集作答。需要 OpenAI API 金鑰；語音層每分鐘收費 $0.05。")
        }
    }

    /// The two voice modes the desktop offers — its schema-side override for a
    /// gateway that declares the field as a plain string
    /// (apps/desktop/src/app/settings/constants.ts:256). The desktop's picker
    /// prefers that list over the schema's own options
    /// (apps/desktop/src/app/settings/config-field.tsx:146), so the phone
    /// offers the same two modes instead of whatever the schema declares.
    private static let voiceChatModes = ["chained", "gpt-live"]

    // MARK: - Transcription

    private var transcriptionSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "stt.enabled",
                title: "啟用語音輸入"
            )

            SettingsConfigField(
                store: config,
                path: "stt.provider",
                title: "語音辨識供應商",
                emptyOption: "（沿用後端預設）"
            )

            SettingsConfigField(
                store: config,
                path: "stt.streaming",
                title: "串流辨識"
            )

            SettingsConfigField(
                store: config,
                path: "stt.echo_transcripts",
                title: "回顯辨識文字"
            )
        } header: {
            SettingsSectionLabel(title: "語音輸入")
        } footer: {
            Text("這些設定屬於後端的語音辨識；手機端的語音輸入按鈕使用 iOS 自己的辨識器。")
        }
    }

    // MARK: - Speech

    private var speechSection: some View {
        Section {
            Toggle("自動朗讀回覆", isOn: Binding(
                get: { settings.autoSpeakReplies },
                set: { settings.autoSpeakReplies = $0 }
            ))

            SettingsConfigField(
                store: config,
                path: "voice.auto_tts",
                title: "後端自動語音輸出"
            )

            SettingsConfigField(
                store: config,
                path: "tts.provider",
                title: "語音輸出供應商",
                emptyOption: "（沿用後端預設）"
            )
        } header: {
            SettingsSectionLabel(title: "語音輸出")
        } footer: {
            Text("iPhone 上的朗讀使用系統語音；後端的語音輸出供應商則用於對話本身。")
        }
    }
}
