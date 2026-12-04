# Hermes Desktop — Settings / Agent Settings / Onboarding / Appearance Screen Inventory (for iOS port)

Source: `/Users/you/Documents/hermes_ios/.reference/hermes-agent/apps/desktop/src`
All paths below are relative to that `src/` root.

Route tables that drive everything below:
- `app/settings/constants.ts` → `SECTIONS` (the 9 config sections) and `app/settings/subpages.ts` → `settingsSubpages()`
- `app/settings/config-subpages.ts` → `CONFIG_SUBPAGES` (per-section child pages)
- `app/settings/appearance-subpages.ts` → `APPEARANCE_SUBPAGES`
- `app/settings/other-subpages.ts` → `OTHER_SUBPAGES` (gateway / keybinds / notifications / sessions / vault / about)
- `app/settings/index.tsx` → `SETTINGS_VIEWS` (the top-level nav) and `SETTINGS_VIEWS` param names (`tab`, `page`, `pview`, `kview`, `bview`)
- `app/agent-settings/settings-routes.ts` → `AGENT_SETTINGS_PAGES` (17 per-agent routes) and `AGENT_SETTINGS_GROUPS`

---

## Global settings shell

### Settings overlay (the settings screen itself)
- desktop files: `app/settings/index.tsx` (`SettingsView`, `SettingsMain`, `SettingsSearchPill`, `SettingsSearchButton`, `useSettingsTypeToSearch`), `app/settings/primitives.tsx`, `app/settings/settings-card.tsx`, `app/settings/subpage-navigation.tsx` (`SettingsSubpageHeader`)
- purpose: The full-screen Settings surface reached from the titlebar gear / global menu — a nav column on the left, a paged content pane on the right.
- shows: A nav rail built from `navGroups`: every `SECTIONS` entry (`config:model`, `config:chat`, `config:appearance`, `config:workspace`, `config:safety`, `config:browser`, `config:memory`, `config:voice`, `config:advanced`), plus **Passwords & Logins** (`vault`) nested beside Browser, **Notifications**, **Billing** (Overview / Plans children), **Providers** (Accounts / API keys / Custom Endpoints / Local Models children), **Gateways**, **Web Access**, **Keyboard Shortcuts**, **Tools & Keys** (Tools / Settings children), **Sessions**, **Backup & Transfer**, **Plugins**, **About**. Icons come from `settingsSubpageIcon()`; the classic skin hides the nav (`OverlayNav`) when `usePortalShell()` (redesign) is on and the redesign shows a search button in the column title instead.
- actions: switch top-level view; switch sub-page; open the settings-scoped ⌘K palette; close the overlay; export / import / reset config from the classic nav footer.
- data: `useRouteEnumParam('tab'|'page'|'pview'|'kview'|'bview')` for routing; `useBillingState()` / `useSubscriptionState()` for the billing nav gating; `$localModelsEnabled` for the Local Models nav entry; `useWebAccessAvailable()` for the Web Access nav entry.
- ios note: This is a `NavigationSplitView` (nav list + detail) on iPad, but on iPhone it must become a `NavigationStack` push per section — the desktop's "nav column + content pane" pattern has no phone equivalent, so budget a Settings root list that pushes each sub-page.

### Settings search (⌘K palette scoped to settings)
- desktop files: `app/settings/index.tsx` (`SettingsSearchPill`, `SettingsSearchButton`, `useSettingsTypeToSearch`), `app/settings/settings-search.ts`, `app/settings/use-settings-search.ts`, `app/settings/settings-manifest.ts` (`SETTING_IDS`, `settingDefinition`)
- purpose: Typing any printable key on the Settings surface (or ⌘K) opens a search palette over every setting row, config field, credential and plugin page.
- shows: A pill with a magnifier and the ⌘K combo in classic; a 30px icon button in the redesign; a search field scoped to `settings`; matched rows labelled from `SETTINGS_MANIFEST` (hand-built rows) plus config-schema fields, credentials and plugin pages.
- actions: type to filter; hit a result to deep-link (`?view=setting-id`) and flash the row; clear the query.
- data: `getHermesConfigSchema()` + `getEnvVars()` via `@/hermes`; `SETTINGS_MANIFEST` (static table of ~60 hand-built rows).
- ios note: iPhone has no keyboard-on-a-page reflex; make this a dedicated "Search settings" field at the top of the Settings root list, and keep the deep-link id so search results can jump to a row.

### Config import / export / reset
- desktop files: `app/settings/config-transfer.tsx` (`ConfigTransferGroup`, `useConfigTransfer`), `app/settings/config-draft.ts`
- purpose: Move the whole `config.yaml` between machines, or reset it to Hermes defaults.
- shows: Export config / Import config / Reset to defaults buttons (classic nav footer; redesign draws them as rows on Advanced); a hidden `.json` file input for import.
- actions: export to a file, import a `.json` file (parse errors surface as "invalid JSON"), reset to defaults behind a confirm.
- data: `getHermesConfigDefaults()`, `getHermesConfigRecord()`, `saveHermesConfig()` from `@/hermes`.
- ios note: Natural fit for the iOS share sheet — export writes a file and offers `UIActivityViewController`; import uses a document picker.

---

## Model (config:model)

### Model › Main model
- desktop files: `app/settings/model-settings.tsx` (`ModelSettings`, `ModelAdvanced`, `MainModelDefaults`, `MainModelControls`, `StaleAuxWarning`), `app/settings/model-select.tsx` (`ModelSelect`), `app/settings/config-settings.tsx`
- purpose: Choose the provider + model that answers, and the reasoning/service knobs around it.
- shows: A provider/model picker popover grouped by provider with searchable model lists (`ModelSelect`); the resolved model id; `model_context_length`; `agent.reasoning_effort` (segmented: minimal/low/medium/high/xhigh); `agent.service_tier`; an inline API-key entry field when an `api_key` provider is picked but unconfigured; a "stale auxiliary assignments" warning banner after a main-model switch (with Reset); a `Restart backend` action when the change needs one; `ModelAdvanced` disclosure (delegation rows) under it.
- actions: pick provider and model, set context length / reasoning effort / service tier, paste an API key inline, reset stale auxiliary slots, restart the backend.
- data: `useHermesConfigRecord(scopeProfile)` + `hermesConfigCacheWriter`; `getGlobalModelOptions()`; `saveHermesConfig()` from `@/hermes`; `onMainModelChanged` callback up to the shell.
- ios note: The provider/model picker is a two-level list (providers → models) — port as a sheet with a searchable list and a per-provider model picker; the "restart backend" button has no phone meaning and can be dropped.

### Model › Fallback models
- desktop files: `app/settings/fallback-models-field.tsx` (`FallbackModelsField`), `app/settings/config-settings.tsx`
- purpose: Configure the provider chain used when the main model fails.
- shows: An ordered list of fallback providers/models, each removable; a card variant under the agent's Model page.
- actions: add a fallback, reorder, remove.
- data: `fallback_providers` config field (`saveHermesConfig`).
- ios note: A simple reorderable list; drag-to-reorder in a `List` is fiddly, so use up/down buttons.

### Model › Auxiliary models
- desktop files: `app/settings/model-settings.tsx` (`auxiliary` state, `staleAuxAssignments`, `SwitchStaleAux`), `app/settings/aux-task-rows.tsx`, `app/settings/agent-config-fields.tsx`
- purpose: Per-task auxiliary models (summarisation, compression, title generation, etc.) each with its own provider/model/reasoning effort.
- shows: One row per auxiliary task with a provider select, model select and reasoning-effort select; a per-row edit sheet; a stale-assignment warning when the task's provider no longer matches the main provider.
- actions: set provider/model/effort per task; reset stale assignments; dismiss the stale warning.
- data: `AuxiliaryModelsResponse` via `@/hermes`; `saveHermesConfig`.
- ios note: A list of tasks each opening a small form sheet — good phone shape.

### Model › Subagents (delegation)
- desktop files: `app/settings/delegation-route-row.tsx`, `app/settings/delegation-model-provider-field.tsx`, `app/settings/delegation/subagent-model-gate.tsx` (`SubagentModelGate`)
- purpose: The default subagent model and the delegation limits that govern it.
- shows: `delegation.model` (rendered by `DelegationRouteRow` inside a `SubagentModelGate`), `delegation.provider`, `delegation.max_iterations`, `delegation.max_concurrent_children`, `delegation.child_timeout_seconds`, `delegation.reasoning_effort`.
- actions: set the subagent model/provider, tune iteration/concurrency/timeout/effort.
- data: `delegation.*` config keys via `saveHermesConfig`; `getGlobalModelOptions()`.
- ios note: Plain numeric/text fields; the model part reuses the same picker sheet as Main model.

### Model › Mixture of Agents (MoA)
- desktop files: `app/settings/model-settings.tsx` (`moaConfigComplete`, `moaSlotComplete`, the `moa` state and preset handling)
- purpose: Configure a Mixture-of-Agents ensemble: several model slots plus a combining model.
- shows: A list of MoA slots (provider + model each); a "new preset" name field and a preset dropdown; completion state per slot (`moaSlotComplete`).
- actions: fill slots, create/select a preset, reset.
- data: `MoaConfigResponse` via `@/hermes`; `saveHermesConfig` (`moa.*`).
- ios note: Advanced and rarely used — a single scrollable form is fine; keep it behind a "Advanced" disclosure.

---

## Chat (config:chat)

### Chat › Behavior
- desktop files: `app/settings/config-settings.tsx` (`ConfigField` rows), `app/settings/config-field.tsx`
- purpose: How the agent talks and what it knows about the user.
- shows: `display.personality` (select from `BUILTIN_PERSONALITIES`), `timezone` (text), `display.show_reasoning` (toggle).
- actions: change personality, set timezone, toggle reasoning display.
- data: config schema fields via `getHermesConfigSchema()` / `saveHermesConfig()`.
- ios note: Three rows — a single form screen.

### Chat › Attachments
- desktop files: `app/settings/config-settings.tsx` (`AttachmentSizeSetting`), `app/settings/settings-manifest.ts` (`chat.attachmentSize`)
- purpose: How images/files are attached and previewed.
- shows: `agent.image_input_mode` (select) plus a device-local cap on the data-URL read size in MB (`AttachmentSizeSetting`, a free-form MB input, main-process guard).
- actions: set the image input mode; set the MB cap.
- data: `agent.image_input_mode` config field; `$dataUrlReadMaxMb` store + `refreshDataUrlReadMaxMb()`.
- ios note: The MB cap is a desktop/Electron artifact; on iOS the equivalent is a photo-picker resize policy — keep the concept, change the implementation.

---

## Appearance (config:appearance)

### Appearance › Overview
- desktop files: `app/settings/appearance-settings.tsx` (`AppearanceSettings`), `app/settings/appearance-overview.tsx` (`AppearanceOverview`), `app/settings/appearance-overview-copy.ts`
- purpose: The redesign's landing card for Appearance — a summary of the look with the advanced controls folded in.
- shows: `AppearanceOverview` with the advanced slot (`AppearanceAdvancedSettings`) behind it; the classic page instead falls through to `AppearanceSettingsDetail` with no sub-page.
- actions: jump to any sub-page; change the advanced rows inline.
- data: nanostores theme/appearance stores.
- ios note: Only exists in the desktop redesign — iOS should use a flat Appearance list rather than an overview card.

### Appearance › General
- desktop files: `app/settings/appearance-settings.tsx` (`RedesignedInterfaceToggle`, `LanguageSwitcher`, `WelcomeScreenRow`, `ModelPricingRow`, `ResumeLastSessionSetting`, `TipsRow`, `ToursRow`, `AppearanceBehaviorSettings`)
- purpose: Locale, splash screen, model pricing display, startup behaviour, tips and tours.
- shows: Simplified/Classic interface toggle; Language switcher row; "Welcome screen" toggle; "Model pricing" toggle; "Resume last session" toggle; "Tips" toggle (with a "reset tips (n)" footnote action); "Tours" toggle.
- actions: toggle the redesigned interface, change language, toggle each behaviour, reset tips.
- data: `$portalShell` / `$interfaceMode` stores, `useI18n().locale`, `$tipsEnabled` / `$spentTipCount` / `resetTips`, `$toursEnabled`, `$resumeLastSession`.
- ios note: Language, resume-last-session and tips/tours all port directly; the "Simplified vs Classic interface" toggle does not.

### Appearance › Theme
- desktop files: `app/settings/appearance-settings.tsx` (`AppearanceThemeSettings`, `ThemePreview`, `MarketplaceThemeResults`), `app/settings/appearance-contrib.tsx`
- purpose: Pick the colour mode (light/dark/system), the installed theme, and install a theme from the VS Code Marketplace.
- shows: A mode row (Light / Dark / System, from `MODE_OPTIONS`); a live `ThemePreview` card per installed theme (label, name, description); a "default theme" badge; a search box that filters installed themes and, for unknown names, queries the Marketplace (`$marketplaceInstalls`, Cmd-K "Install theme…").
- actions: set mode; pick a theme; search and install a marketplace theme.
- data: `useTheme()` (`availableThemes`, `themeName`, `defaultThemeName`, `mode`, `setTheme`, `setMode`); `$marketplaceInstalls`.
- ios note: Light/Dark/System maps to `UITraitCollection`; the marketplace install is desktop-only (the Marketplace is searched by the main process) — drop it.

### Appearance › Typography
- desktop files: `app/settings/appearance-settings.tsx` (`AppearanceTypographySettings`, `UiScaleRow`, `ChatTextScaleRow`), `app/settings/chat-font-setting.tsx` (`ChatFontSetting`), `app/settings/terminal-font-setting.tsx` (`TerminalFontSetting`)
- purpose: Text size and fonts.
- shows: Interface scale (`UiScaleRow`, a percentage slider); Chat text size (`ChatTextScaleRow`); Chat font family (`ChatFontSetting`); Terminal font family (`TerminalFontSetting`).
- actions: set interface scale, chat text size, chat font, terminal font.
- data: appearance nanostores + `saveHermesConfig` for the font settings.
- ios note: Use `UIFontMetrics` / Dynamic Type for the chat text size; a system-font-only choice is honest on iOS.

### Appearance › Window & layout
- desktop files: `app/settings/appearance-settings.tsx` (`AppearanceWindowLayoutSettings`, `WindowDeviceRows`, `WindowTranslucencySetting`, `FileBrowserRow`, `ComposerPopoutRow`, `BackdropRow`, `ThreadTimelineRow`), `app/settings/interface-mode-settings.tsx` (`InterfaceModeSettings`), `app/settings/minimize-to-tray-setting.tsx` (`MinimizeToTraySetting`)
- purpose: Chrome, panels, and how the desktop window is arranged.
- shows: Interface mode (Simple / Advanced) toggle; Tab strip toggle; App actions (titlebar) toggle; Reading width (redesign only); Spacing / session density; Thread timeline visibility; Translucency slider; Minimise-to-tray toggle; File browser toggle; Composer pop-out gestures toggle; Backdrop toggle; Resume last session.
- actions: toggle each; drag the translucency slider.
- data: appearance nanostores; `$hideThreadTimeline`, `$backdrop`, `$fileBrowserOpen`, `$composerPopoutGesturesEnabled`, `$sessionDensity`.
- ios note: Most of this is desktop chrome (tabs, titlebar, tray, backdrop) and does not port; the reading-width and density controls do.

### Appearance › Chat display
- desktop files: `app/settings/appearance-settings.tsx` (`AppearanceChatPresentationSettings`, `AppearanceChatInteractionSettings`, `BubbleRow`, `TextDirectionRow`, `VibeHeartsRow`, `ToolCallsRow`, `HideCodeDiffsRow`, `CollapseThinkingRow`, `LinkPreviewsRow`, `ReactionsRow`)
- purpose: How conversation turns, tool calls and reactions are rendered.
- shows: User bubble opacity (`BubbleRow`); Text direction LTR/RTL (`TextDirectionRow`); Vibe hearts celebration (`VibeHeartsRow`); Tool call display mode (`ToolCallsRow`); Hide code diffs (`HideCodeDiffsRow`); Collapse thinking by default (`CollapseThinkingRow`); Link previews (`LinkPreviewsRow`); Reactions (`ReactionsRow`).
- actions: toggle/set each.
- data: appearance nanostores (`$reactionsEnabled`, `$vibeHearts`, `$toolView`, `$hideCodeDiffs`, `$reasoningCollapsed`, `$embeds`, `$userBubble`, `$textDirection`).
- ios note: Tool-call display mode, collapse-thinking, link previews and RTL direction all port; the bubble-opacity slider becomes a simple opacity setting.

### Appearance › Pet
- desktop files: `app/settings/appearance-settings.tsx` (`PetSettings` mount), `app/settings/pet-settings.tsx` (`PetSettings`)
- purpose: The optional on-screen companion/mascot.
- shows: A "choose a pet" row plus the pet's own options.
- actions: pick/turn off the pet.
- data: pet nanostore (`$pet`).
- ios note: A fun iOS-native candidate (a small floating `SpriteView`/`Canvas` overlay) — cheap to keep, but scope it deliberately.

### Appearance › Advanced (redesign grouping)
- desktop files: `app/settings/appearance-settings.tsx` (`AppearanceAdvancedSettings`, `AdvancedGroup`), `app/settings/appearance-advanced-copy.ts`
- purpose: The redesign's grouped dump of every appearance row — Text, Chat, Layout, Device.
- shows: **Text** — interface scale, chat font, text direction; **Chat** — tool calls, hide code diffs, collapse thinking, link previews, reactions, vibe hearts, bubble; **Layout** — spacing, reading width, thread timeline, model pricing, welcome screen; **Device** — theme gallery, terminal font, interface mode, window rows, backdrop, file browser, composer pop-out, resume last session, tips & tours, pet.
- actions: same as the sub-pages.
- data: appearance stores.
- ios note: This is a grouping, not a distinct screen — port it as the flat Appearance list on iPhone.

---

## Workspace (config:workspace)

### Workspace › Projects & discovery
- desktop files: `app/settings/config-settings.tsx`, `app/settings/config-field.tsx`
- purpose: Where the agent works and which repos it may scan.
- shows: `terminal.cwd` (default working directory); `desktop.repo_scan_enabled`; `desktop.repo_scan_roots`; `desktop.repo_scan_exclude_paths`.
- actions: set the cwd, enable/disable repo scan, add/remove scan roots and exclude paths.
- data: `saveHermesConfig`; `repoDiscoveryPolicyFromConfig` / `scanAndRecordRepos` in `@/store/projects`.
- ios note: The cwd concept survives as a "working folder" the user picks via the iOS document picker; repo scanning does not.

### Workspace › Shell environment
- desktop files: `app/settings/config-settings.tsx`
- purpose: How the agent's shell behaves.
- shows: `terminal.persistent_shell` (toggle), `terminal.env_passthrough` (toggle).
- actions: toggle both.
- data: config schema fields.
- ios note: Shell concepts don't exist on iOS — this sub-page has no phone equivalent unless a remote-shell mode is added.

### Workspace › Files & execution
- desktop files: `app/settings/config-settings.tsx`
- purpose: File reading and code execution limits.
- shows: `code_execution.mode` (select), `file_read_max_chars` (number).
- actions: set the execution mode and the read cap.
- data: config schema fields.
- ios note: `code_execution.mode` maps onto whether the iOS agent may run code on-device at all — an important capability gate.

---

## Safety (config:safety)

### Safety › Approvals
- desktop files: `app/settings/config-settings.tsx`, `app/settings/portal-safety-fields.tsx` (`PortalSafetySettings`)
- purpose: What the agent must ask before doing.
- shows: `approvals.mode` (select), `approvals.timeout` (number), `approvals.mcp_reload_confirm` (toggle), `command_allowlist` (list).
- actions: set the mode, timeout, toggle reload confirmation, edit the allowlist.
- data: config schema fields via `saveHermesConfig`.
- ios note: The approval mode/timeout are core to an iOS agent; the command allowlist is only meaningful for a shell tool, so gate it.

### Safety › Privacy & network
- desktop files: `app/settings/config-settings.tsx`, `app/settings/portal-safety-fields.tsx`, `app/settings/shared-metrics-settings.tsx` (`SharedMetricsSettings`)
- purpose: Secret redaction, private-URL rules, and the shared-metrics opt-in.
- shows: `security.redact_secrets` (toggle), `security.allow_private_urls` (toggle); plus `SharedMetricsSettings` — two coupled opt-ins (usage metrics + crash reports) with a consent side effect, on its own RPC rather than the generic field autosave.
- actions: toggle redaction and private URLs; accept or decline the shared-metrics consent.
- data: config fields; shared-metrics via its own gateway RPC (`shared_metrics.status`).
- ios note: The metrics consent is a first-run-grade decision — surface it during iOS onboarding, not buried in Settings.

### Safety › Checkpoints
- desktop files: `app/settings/config-settings.tsx`
- purpose: Snapshot/rollback of the agent's work.
- shows: `checkpoints.enabled` (toggle).
- actions: toggle checkpoints.
- data: config schema fields.
- ios note: Depends on whether the iOS build can snapshot a workspace — likely desktop-only.

---

## Browser (config:browser)

### Browser › Browser profile
- desktop files: `app/settings/config-settings.tsx`, `app/settings/browser-real-profile-panel.tsx` (`BrowserRealProfilePanel`)
- purpose: Whether the browser tool uses the user's real browser profile (with its saved logins) or an isolated one.
- shows: `browser.use_real_profile` (toggle); the real-profile panel with sign-in detection (`browser-real-profile-signins.test.tsx`).
- actions: toggle the real profile; sign a site in.
- data: `browser.use_real_profile` config field; `saveHermesConfigRecord` from `@/hermes`.
- ios note: No real browser profile on iOS — this page is desktop-only; the iOS browser tool (if any) is a WKWebView with its own cookie store.

### Browser › Local & private URLs
- desktop files: `app/settings/config-settings.tsx`
- purpose: Whether the browser tool may reach private/local addresses.
- shows: `browser.allow_private_urls` (toggle), `browser.auto_local_for_private_urls` (toggle).
- actions: toggle both.
- data: config schema fields.
- ios note: Direct network access from iOS is restricted; this page likely becomes a capability notice rather than a setting.

---

## Memory & Context (config:memory)

### Memory › Persistent memory
- desktop files: `app/settings/memory/memory-layers.tsx` (`MemoryLayersSlot`, `MemoryLayersPanel`, `MemoryLayersSummary`, `memoryProviderRows`), `app/settings/memory/connect.tsx` (`MemoryConnect`), `app/settings/config-settings.tsx`
- purpose: Turn the agent's long-term memory layers on or off and see each layer's status.
- shows: Builtin layer toggles — memory (`memory.memory_enabled`) and user profile (`memory.user_profile_enabled`); `memory.memory_char_limit`; `memory.user_char_limit`; `memory.provider` (select); the **Memory layers summary card**: one row per provider layer with a status (ok / degraded / failed), a name, a character count and a Retry action; a `MemoryConnect` link when an external memory provider is selected.
- actions: toggle each layer, set char limits, pick a provider, retry a failed layer, connect an external provider.
- data: `getMemoryStatus()` from `@/hermes`; `memory.*` config fields; `refreshMemoryStatus()` store.
- ios note: The layer-status card is the useful part — port it as a compact "Memory" status row with a per-layer detail sheet.

### Memory › Context & compression
- desktop files: `app/settings/config-settings.tsx`
- purpose: How the context window is managed and compressed.
- shows: `context.engine` (select), `compression.enabled` (toggle), `compression.threshold`, `compression.target_ratio`, `compression.protect_last_n`, `compression.codex_gpt55_autoraise` (toggle), `auxiliary.compression.timeout`.
- actions: set each value.
- data: config schema fields.
- ios note: Mostly a power-user page; keep the fields but group them behind a disclosure.

### Memory provider configuration (external provider)
- desktop files: `app/settings/memory/provider-config-panel.tsx` (`ProviderConfigPanel`), `app/settings/memory/provider-config-modal.tsx` (`ProviderConfigModal`), `app/settings/memory/field-control.tsx` (`FieldControl`, `FieldTitle`), `app/settings/memory/connect.tsx` (`MemoryConnect`)
- purpose: Configure the credentials for an external memory backend (Mem0, etc.) once `memory.provider` selects it.
- shows: A per-field form rendered from the provider's field descriptors (`FieldTitle` + `FieldControl` — text/mono inputs); an OAuth "Connect" flow with polling (`MemoryConnect`, 1.5s poll, 120s timeout) showing a pending/failed state; the same fields in a modal form.
- actions: enter the provider's API keys/URLs, save, start an OAuth connect, retry.
- data: `getMemoryProviderConfig()` / `saveMemoryProviderConfig()` / `getMemoryProviderOAuthStatus()` / `startMemoryProviderOAuth()` from `@/hermes`.
- ios note: A generic credential form — the field descriptors make it a generated form, easy to render from JSON on iOS.

---

## Voice (config:voice)

### Voice › Voice conversation
- desktop files: `app/settings/config-settings.tsx`, `app/settings/voice-provider-fields.tsx` (`VoiceProviderFields`), `app/settings/config-field-voice-locale.test.tsx`
- purpose: Live voice mode settings.
- shows: `voice.voice_chat_mode` (segmented on the agent page; select globally), `voice.max_recording_seconds`, `voice.client_direct` (toggle), and the `voice.gpt_live.*` prefix — `voice`, `instructions`; a desktop-only "Read replies aloud" toggle (`$autoSpeakReplies`) with a voice-shortcut hint row.
- actions: set the voice mode, max recording length, client-direct flag, GPT-Live voice/instructions, toggle read-aloud.
- data: `voice.*` config fields; `$autoSpeakReplies` / `$voice-prefs` store.
- ios note: The strongest native opportunity in the whole area — `AVAudioSession` + speech recognition map to `voice.voice_chat_mode` and `voice.client_direct` directly.

### Voice › Speech to text
- desktop files: `app/settings/config-settings.tsx`, `app/settings/voice-provider-fields.tsx`
- purpose: Transcription engine selection and options.
- shows: `stt.enabled` (toggle), `stt.provider` (select), `stt.streaming` (toggle), `stt.echo_transcripts` (toggle), `stt.local.model` / `stt.local.language`, `stt.openai.model` / `stt.openai.streaming_model`, `stt.groq.model`, `stt.mistral.model`, `stt.xai.model`, `stt.deepinfra.model`, `stt.elevenlabs.model_id` / `.language_code` / `.tag_audio_events` / `.diarize`.
- actions: set provider/model per STT backend, toggle streaming and echo.
- data: config schema fields; `voiceFieldVisible()` hides fields for unselected providers.
- ios note: On iOS, the only sensible STT is the system one — replace the provider list with "System dictation" and hide the rest.

### Voice › Text to speech
- desktop files: `app/settings/config-settings.tsx`, `app/settings/voice-provider-fields.tsx`, `app/settings/constants.ts` (`PROVIDER_GROUPS`, ElevenLabs voice options)
- purpose: Speech synthesis voice selection.
- shows: `voice.auto_tts` (toggle), `tts.provider` (select), `tts.edge.voice`, `tts.openai.model` / `.voice`, `tts.elevenlabs.voice_id` (select, options fetched live via `getElevenLabsVoices()`) / `.model_id` / `.language_code`, `tts.xai.voice_id` / `.language` / `.speed` / `.auto_speech_tags` / `.optimize_streaming_latency` / `.sample_rate` / `.bit_rate`, `tts.minimax.model` / `.voice_id`, `tts.mistral.model` / `.voice_id`, `tts.gemini.model` / `.voice`, `tts.neutts.model` / `.device`, `tts.kittentts.model` / `.voice`, `tts.piper.voice`, `tts.deepinfra.model` / `.voice`.
- actions: pick a provider and voice; tune speed, sample rate, bit rate; toggle auto-TTS.
- data: config fields; `getElevenLabsVoices()` from `@/hermes`.
- ios note: iOS has excellent built-in voices — collapse this page to "System voice / Speak replies automatically" and treat every backend voice as an optional premium row.

---

## Advanced (config:advanced)

### Advanced › Desktop & startup
- desktop files: `app/settings/config-settings.tsx` (`DesktopDeviceSettings`, `ConfigTransferGroup`), `app/settings/quick-entry-settings.tsx` (`QuickEntrySettings`), `app/settings/onboarding-settings.tsx` (`OnboardingSettings`), `app/settings/config-transfer.tsx`
- purpose: Device-local desktop behaviour (not `config.yaml`) plus config import/export/reset.
- shows: Keep awake (segmented: Off / While working / Always); Disable F12 (toggle); Always open links externally (toggle); Quick Entry enable + its global shortcut; **Run onboarding again** button; the ConfigTransferGroup (Export / Import / Reset).
- actions: set the keep-awake mode, toggle devtools and external links, set the Quick Entry chord, re-run onboarding, export/import/reset config.
- data: `$keepAwakeMode`, `$disableF12`, `$alwaysExternalLinks` stores; `loadQuickEntrySettings`/`saveQuickEntrySettings` (main process); `startOnboarding`/`startSetupGuide` from `@/store/onboarding-run` and `@/store/setup-guide`; `getHermesConfigDefaults`/`getHermesConfigRecord`/`saveHermesConfig`.
- ios note: Almost all of this is desktop-specific. Keep only "Run setup again" and the config export/import; keep-awake and Quick Entry become iOS background-task / Shortcut concerns.

### Advanced › Agent limits
- desktop files: `app/settings/config-settings.tsx`
- purpose: Hard limits on an agent turn.
- shows: `agent.max_turns` (number), `agent.api_max_retries` (number), `agent.service_tier` (select).
- actions: set each limit.
- data: config schema fields.
- ios note: Directly relevant on iOS (battery/metering) — a good candidate to surface near the composer.

### Advanced › Tool access
- desktop files: `app/settings/config-settings.tsx`, `app/settings/config-field.tsx`
- purpose: Which toolsets the agent may use and whether it must call tools.
- shows: `toolsets` (multi-select), `agent.tool_use_enforcement` (select).
- actions: enable/disable toolsets; set enforcement.
- data: config schema fields.
- ios note: On iOS this becomes the app's capability allow-list (Files, Photos, Calendar, Location) — reframe from "toolsets" to iOS permissions.

### Advanced › Terminal backend
- desktop files: `app/settings/config-settings.tsx`, `app/settings/terminal-backend-panel.tsx` (`TerminalBackendPanel`, also mounted from `app/capabilities/toolsets/toolset-detail.tsx`)
- purpose: Where the agent's shell runs.
- shows: `terminal.backend` (select), `terminal.timeout`, `terminal.docker_image`, `terminal.singularity_image`, `terminal.modal_image`, `terminal.daytona_image`; plus the backend-config panel (`getTerminalBackends()`, `selectTerminalBackend()`).
- actions: pick a backend, set the timeout, set the per-backend image.
- data: `getTerminalBackends` / `selectTerminalBackend` from `@/hermes`; config fields.
- ios note: No local shell on iOS — this page becomes "Remote shell" only, if a remote backend is reachable.

### Advanced › Output limits
- desktop files: `app/settings/config-settings.tsx`
- purpose: How much tool output is kept and how many snapshots exist.
- shows: `tool_output.max_bytes`, `tool_output.max_lines`, `tool_output.max_line_length`, `checkpoints.max_snapshots`.
- actions: set each limit.
- data: config schema fields.
- ios note: Truncation limits matter more on a phone (small screens) — keep them, maybe with smaller defaults.

---

## Providers

### Providers › Accounts
- desktop files: `app/settings/providers-settings.tsx` (`ProvidersSettings`, `ConnectedProviderRow`, `OAuthPicker`, `ProviderAccountFooter`, `NoProviderKeys`), `app/settings/connections-registry.tsx`, `app/settings/combobox-input.tsx`
- purpose: Sign in to model providers with OAuth and manage the connected accounts.
- shows: One card per OAuth provider (Nous Portal, Anthropic, xAI, Google, OpenRouter, …) from `listOAuthProviders()` — each with a name, pitch/description, a **Connected** tag with the account email, a Free-tier tag, and Connect / Disconnect / Sign out buttons; a provider picker popover (`OAuthPicker`) with a filter box; a footer linking to the provider's console.
- actions: connect a provider (OAuth), disconnect / sign out, change the account on a provider that supports it, open the provider console.
- data: `listOAuthProviders()`, `disconnectOAuthProvider()` from `@/hermes`; the onboarding overlay owns the OAuth flow (the page watches `$desktopOnboarding.manual` to re-read state afterwards).
- ios note: Provider OAuth on iOS must use `ASWebAuthenticationSession`; the desktop's "run this CLI command in the terminal" fallback for CLI-managed providers has no phone equivalent — hide it.

### Providers › API keys
- desktop files: `app/settings/providers-settings.tsx` (`RedesignProviderKeys`, `buildProviderKeyGroups`), `app/settings/env-credentials.tsx` (`useEnvCredentials`), `app/settings/credential-key-ui.tsx` (`CredentialKeyCard`, `credentialPlaceholder`, `credentialRowLabel`), `app/settings/constants.ts` (`PROVIDER_GROUPS`)
- purpose: Paste API keys per provider, folded into one card per provider.
- shows: Provider cards grouped by longest-prefix match (`providerGroup` in `helpers.ts`) — Nous Portal, Fireworks AI, OpenRouter, Anthropic, xAI, Gemini, DeepSeek, DashScope (Qwen), GLM / Z.AI, Kimi, MiniMax, … each with a name, one-line description, a docs/console URL and its env-var rows (a primary key + advanced keys); a free-text filter over provider name / env-var key / description; per-key reveal, edit and delete.
- actions: paste a key, reveal a stored key, delete a key, filter the list, open the provider's console.
- data: `getEnvVars()`, `setEnvVar()`, `deleteEnvVar()`, `revealEnvVar()` from `@/hermes` (per-profile env store).
- ios note: This is a high-value, high-security screen — the secret must go to the iOS Keychain, never `UserDefaults`. The provider list is static enough to ship as a bundled JSON table.

### Providers › Custom Endpoints
- desktop files: `app/settings/custom-endpoints-settings.tsx` (`CustomEndpointsSettings`, endpoint list and form)
- purpose: Point Hermes at an OpenAI-compatible endpoint you host yourself.
- shows: A list of endpoints — name, `base_url` in mono, model, API-key preview (or "API key set"), an **Active** pill on the current one, a `config.yaml` pill for direct-config entries; a **Use** button per endpoint; a delete button (hidden for direct-config entries); an Add/Edit form with name, base URL, model, API key, and a model-discovery step listing discovered models.
- actions: add, edit, delete, activate an endpoint; discover models from a base URL.
- data: custom-endpoints API via `@/hermes`; `saveHermesConfig` for direct-config entries.
- ios note: A good "bring your own backend" feature for iOS (Ollama on a LAN box, OpenRouter, etc.).

### Providers › Local Models
- desktop files: `app/settings/local-models-settings.tsx` (`LocalModelsSettings`, `ScopedLocalModelsSettings`), `app/settings/local-models-quickstart.tsx` (`LocalModelsQuickstart`), `app/settings/local-models-hardware-section.tsx` (`LocalModelsHardwareSection`), `app/settings/local-models-models-section.tsx` (`LocalModelsModelsSection`), `app/settings/local-models-runtime-section.tsx` (`LocalModelsRuntimeSection`), `app/settings/local-models-browse.tsx` (`LocalModelsBrowseSection`), `app/settings/local-model-download-progress.tsx`
- purpose: Run models on this machine instead of in the cloud (behind the `--local` launch flag).
- shows: A quickstart hero card (one-button setup) until expanded; a **hardware section** (what this machine can run); a **runtime section** (runtime status, jobs, last error); a **models section** (installed models, delete, download progress with pause/resume); a **browse section** (Hugging Face model catalogue with a search).
- actions: run the quickstart, download/pause/resume/delete a model, browse and install from the catalogue, expand to the full pane.
- data: local-model API in `@/hermes` (`local-models-actions.ts`: catalog, hardware, runtime jobs, install/pause/resume/delete).
- ios note: A phone cannot host a local LLM in practice — this page should be **absent** from the iOS build (and `pview=local` deep links should fall back to Accounts, as the desktop already does behind the flag).

---

## Tools & Keys (keys)

### Tools & Keys › Tools
- desktop files: `app/settings/keys-settings.tsx` (`KeysSettings`, `KEYS_VIEWS`, `VIEW_CATEGORIES`), `app/settings/env-credentials.tsx`, `app/settings/credential-key-ui.tsx`, `app/settings/env-var-actions-menu.tsx`
- purpose: The API keys that belong to *tools* (web search, browser, image, etc.) rather than to a model provider.
- shows: Credential cards for env vars whose backend `category` is `tool` — a masked value, a placeholder hint, reveal/edit/save/delete via the env-var actions menu; sorted by key name; each card deep-linkable (`?tab=keys&key=<ENV_KEY>` expands and flashes it).
- actions: set, reveal, delete a tool credential.
- data: `getEnvVars` / `setEnvVar` / `deleteEnvVar` / `revealEnvVar` from `@/hermes`, filtered to `category === 'tool'` and excluding `channel_managed` rows.
- ios note: Same Keychain requirement as provider keys; the category split (`tool` vs `setting` vs `messaging`) is a backend taxonomy that ported as-is.

### Tools & Keys › Settings
- desktop files: `app/settings/keys-settings.tsx`, `app/settings/env-credentials.tsx`
- purpose: Gateway-wide env vars that are not model providers or tools (API server URL, webhook URL, proxy).
- shows: Credential cards for env vars whose category is `setting` or `messaging` (messaging rows are only the gateway-wide ones such as `GATEWAY_PROXY`; platform messaging credentials are `channel_managed` and hidden — they live on the Messaging page).
- actions: set, reveal, delete a gateway credential.
- data: `getEnvVars` / `setEnvVar` / `deleteEnvVar` / `revealEnvVar` from `@/hermes`.
- ios note: Most of these are gateway-admin concerns — on iOS keep only what the phone's own connection needs.

---

## Passwords & Logins (vault)

### Vault › Saved credentials
- desktop files: `app/settings/vault-settings.tsx` (`VaultSettings`), `app/settings/vault-rows.tsx`, `app/settings/settings-owner-request.ts` (`useVaultOwnerRequest`)
- purpose: The credential vault the browser tool fills from — saved logins, cards and notes.
- shows: A list of vault items grouped by kind (login / card / note) with label, origin and a masked secret; an **Add** action opening a form (kind, label, origin, secret fields); row actions to reveal, edit and delete (delete behind a confirm); a deep link that opens the Add dialog pre-filled (`hermes://open/settings?tab=vault&kind=login&label=…`); the secret fields are cleared the moment the form closes.
- actions: add a credential, reveal, edit, delete; unlock an external source.
- data: `vault.list`, `vault.item.add/update/delete`, `vault.sources`, `vault.source.set`, `vault.lock`, `vault.unlock` gateway methods.
- ios note: The vault must live in the iOS Keychain with the master password as a local-auth-gated key — the "unlock with master password" flow maps to `LocalAuthentication`.

### Vault › Password managers
- desktop files: `app/settings/vault-settings.tsx` (source list, unlock dialog, `setSourceEnabled`, `lockSource`, `unlockSource`)
- purpose: Connect external password managers (1Password, Bitwarden, macOS Keychain) as vault sources.
- shows: One row per external source with its display name and a needs-unlock state; an enable/disable toggle per source; a **Lock** action; an unlock dialog asking for the master password (the password lives only in dialog state and is wiped after the request).
- actions: enable/disable a source, lock it, unlock it with a master password.
- data: `vault.sources`, `vault.source.set`, `vault.lock`, `vault.unlock` gateway methods (queried with `staleTime: 0` so manager detection refreshes).
- ios note: 1Password/Bitwarden SDKs are available on iOS, but they are a big dependency — defer this page behind a capability flag.

---

## Gateways (gateway)

### Gateways › Primary gateway
- desktop files: `app/settings/gateway-settings.tsx` (`GatewaySettings`, `GatewayConnectionSettings`, `GatewayDiagnosticsRows`, `GatewayPageTail`), `app/settings/gateway-mode-section.tsx` (`GatewayModeSection`), `app/settings/connection-editor.tsx`, `app/settings/connection-row.tsx`, `app/settings/connection-status.ts`, `app/settings/keychain-encryption-setting.tsx` (`KeychainEncryptionSetting`)
- purpose: Choose which Hermes backend this app talks to and how it authenticates.
- shows: **Four mode cards** (`GatewayModeSection`): *Local gateway* (private backend on localhost, the default, works offline), *Hermes Cloud* (sign in once, pick from your agents — no URL to paste), *Remote gateway* (drive a backend elsewhere), *SSH* (a Hermes host over SSH). Classic order is local/cloud/remote/ssh; the redesign leads with cloud. Then, per mode: the Cloud panel (sign in to Hermes Cloud, an org picker when the account is multi-org, a "Your agents" list with a Connect button per agent, a "Saved Cloud gateways" list with Use/Active); the Remote panel (Remote URL field, a live auth probe that decides token vs OAuth vs password, Sign in / Sign out, a session-token field, a plain-text-storage confirmation dialog); the SSH panel (host picker with suggestions, host, user, port, key path, Hermes path on the remote); an **env override** banner when a launch flag fixed the connection (everything read-only); an **Encrypt saved secrets with the OS keychain** toggle; a **Diagnostics** row that reveals `desktop.log`; Save-for-next-restart / Save-and-reconnect actions.
- actions: pick a mode, sign in / sign out, paste a token, connect a cloud agent, pick an SSH host, test the connection, toggle keychain encryption, open logs, save & reconnect.
- data: `window.hermesDesktop.getConnectionConfig/saveConnectionConfig/testConnectionConfig` (main process); `useRemoteSetup()` (probe, OAuth, token) from `components/remote-setup/`; `refreshConnectionsRegistry()`; `useKeychainEncryption()`.
- ios note: This is the most important settings screen on iOS — it decides what the phone talks to. The SSH panel is desktop-only; Local is impossible on iOS (no Python runtime), so iOS realistically ships **Remote** and **Cloud** only.

### Gateways › Saved connections
- desktop files: `app/settings/gateway-settings.tsx` (the `devices` branch → `ConnectionsRegistrySection`), `app/settings/connections-registry.tsx` (`ConnectionsRegistrySection`, `useConnectionsRegistry`), `app/settings/connection-row.tsx`, `app/settings/connection-editor.tsx`
- purpose: The registry of every saved gateway (local, remote, SSH, cloud) with per-connection labels and status.
- shows: One row per saved connection — kind, label, URL, status; an editor to add/rename/remove a connection; a failure state with a retry.
- actions: add, rename, remove, activate a connection.
- data: `refreshConnectionsRegistry()` / `$connectionsRegistry` from `@/app/gateway/hooks/use-connections-registry`.
- ios note: Collapse to a single "Connection" row plus an account picker — multi-machine management belongs on desktop.

### Gateways › Remote updates
- desktop files: `app/settings/gateway-settings.tsx` (`GatewayManagedUpdates`), `app/settings/managed-updates-section.tsx` (`ManagedUpdatesSection`)
- purpose: Push Hermes updates to SSH-connected remote machines.
- shows: A list of SSH connections with their current remote version, an update button and update status; an empty state explaining that an SSH connection must be added first; an unavailable state when the desktop build lacks managed-update support.
- actions: update a remote machine, check its version.
- data: `refreshConnectionsRegistry()`; `managedUpdatesSupported()`.
- ios note: **Do not port.** Purely a desktop/SSH administration feature.

---

## Web Access (web-access)

### Web Access
- desktop files: `app/settings/web-access-settings.tsx` (`WebAccessSettings`, `WebAccessForm`, `WhereRow`, `MultiAccountNotice`, `StartProgress`, `useWebAccessAvailable`)
- purpose: Serve the Hermes web app from this machine so a phone or another browser can reach it.
- shows: A status pill (idle / starting / serving / error); the address the web app is (or would be) served at, with an external-link button; a mode switch (**LAN** vs **Public** URL) plus a public-URL field; a port field; a Start/Stop action with a progress line ("Downloading…", "Starting…"); a multi-account notice; the last-read timestamp.
- actions: start/stop the server, switch LAN vs public, set the port and public URL, open the served URL.
- data: `getWebAccessStatus()` + web-access start/stop via `@/hermes`; polled every `STATUS_POLL_MS` with a focus refetch.
- ios note: **Do not port** — iOS cannot serve a local HTTP server to the LAN. The phone is the *client* of this feature, which is the key inversion for the iOS port.

---

## Notifications

### Notifications › Desktop alerts
- desktop files: `app/settings/notifications-settings.tsx` (`NotificationsSettings`, `BrowserPermissionRow`, `PhonePresenceRow`), `app/settings/settings-manifest.ts` (`notifications.enableAll`, `notifications.kind-*`, `notifications.browserPermission`, `notifications.phonePresence`)
- purpose: Which events raise a native notification.
- shows: A master "enable all notifications" toggle; per-kind toggles — **approval**, **input**, **turn done**, **turn error** (primary) plus the additional kinds from `NATIVE_NOTIFICATION_KINDS`; a browser-permission row ("default / allow / blocked"); a **phone presence** row (the phone is active / away / idle — the desktop knows the phone's state).
- actions: toggle the master switch, toggle each kind, grant browser notification permission, change the phone's presence state.
- data: `$nativeNotifyPrefs` store + `setNativeNotifyEnabled` / `setNativeNotifyKind`; `askBrowserNotificationPermission()`; `sendTestNativeNotification()`; phone presence via the phone link.
- ios note: On iOS this becomes `UNUserNotificationCenter` with categories per kind, and the *phone presence* row becomes a live signal the desktop can read — an inversion worth designing deliberately (iOS pushes presence, desktop consumes).

### Notifications › Sounds
- desktop files: `app/settings/notifications-settings.tsx` (the `soundsCard`)
- purpose: Haptics and the completion chime.
- shows: A "Mute sounds" toggle; a completion-sound variant dropdown (from `COMPLETION_SOUND_VARIANTS`) with a Preview button that plays the chosen chime.
- actions: mute, pick a chime, preview it.
- data: `$hapticsMuted`, `$completionSoundVariantId` stores; `previewCompletionSound()`.
- ios note: iOS haptics are one channel, not a set — the variant dropdown collapses to a system sound picker or nothing.

---

## Keyboard Shortcuts (keybinds)

### Keyboard Shortcuts › Key bindings
- desktop files: `app/settings/keybind-settings.tsx` (`KeybindSettings`, `ShortcutSettings`, `CategoryHeader`, `KeybindRow`, `ReadonlyRow`)
- purpose: Rebind the app's keyboard shortcuts.
- shows: A search box over actions; collapsible **categories** of actions (`CategoryHeader`); one row per action (`KeybindRow`) showing the action label and its current combo, with a conflict warning badge (amber) when the combo collides; readonly OS combos in a separate list (`ReadonlyRow`); a screenshot-capture action when the host supports it.
- actions: search, expand/collapse a category, record a new combo, clear a binding.
- data: `$bindings` / `$offeredKeybindActions` stores in `@/store/keybinds`; `bindingsFor()`.
- ios note: iPhone has no keyboard shortcuts — a hard keyboard (iPad) can use these; on iPhone the whole page should be hidden rather than shown empty.

### Keyboard Shortcuts › HUD gesture
- desktop files: `app/settings/keybind-settings.tsx` (the `hud-gesture` branch), `app/settings/hud-modifier-settings.tsx` (`HudModifierSettings`)
- purpose: The modifier + chord that summons the HUD.
- shows: A modifier picker (Ctrl / Alt / Command / Option) and a key chord row.
- actions: change the modifier, change the chord.
- data: `window.hermesDesktop.hudModifier` (main process) + `@/store/hud-modifier`.
- ios note: Desktop-only. Hide.

### Keyboard Shortcuts › Screen capture
- desktop files: `app/settings/keybind-settings.tsx` (the `screen-capture` branch), `app/settings/screenshot-settings.tsx` (`ScreenshotSettings`)
- purpose: The screenshot shortcut and its capture behaviour.
- shows: An enable toggle, the shortcut combo, and capture options.
- actions: toggle, set the combo.
- data: `window.hermesDesktop.screenshot` (main process).
- ios note: iOS has a system screenshot gesture; the equivalent is "attach a screenshot" in the composer, not a global shortcut.

---

## Sessions

### Sessions › Archive & retention
- desktop files: `app/settings/sessions-settings.tsx` (`SessionsSettings`, `ArchivedSessionsSettings`, `AutoArchiveSetting`, `AutoArchivePeriodRow`)
- purpose: Browse archived chats and set how long they are kept.
- shows: A list of archived sessions (title, profile, last-active) with a per-row **Restore** action; an empty state; an **Auto-archive** toggle with an age period row (days).
- actions: restore a session, delete one permanently, toggle auto-archive, set the retention period.
- data: `listEveryArchivedSession()`, `setSessionArchived()`, `deleteSession()` from `@/hermes`; `auto-archive.ts` for the policy.
- ios note: A flat list with swipe-to-restore — a natural phone screen.

### Sessions › Default project folder
- desktop files: `app/settings/sessions-settings.tsx` (`DefaultProjectDirSetting`), `app/settings/sessions-settings.tsx` (`DefaultProjectDirSetting`, compact variant)
- purpose: The folder new sessions start in.
- shows: The current path (or "Not set") with a choose action.
- actions: pick a folder, clear it.
- data: `@/store/projects` / `DefaultProjectDirSetting`'s own store.
- ios note: Use the iOS document picker / a saved "working folder" bookmark.

---

## Billing

### Billing › Overview
- desktop files: `app/settings/billing/index.tsx` (`BillingSettings`, `BillingSettingsContent`, `RedesignBillingOverview`, `SummaryCard`, `NoticeCard`, `CurrentPlanCard`, `AccountRow`, `BuyCreditsRow`, `UsageRow`, `UsageBar`, `PaymentMethodAside`, `KeepGoingOnCreditsRow`), `app/settings/billing/current-plan-card.tsx`, `app/settings/billing/use-billing-state.ts` (`useBillingState`, `useSubscriptionState`, `deriveBillingView`), `app/settings/billing/api.ts` (`createBillingApi`, `useBillingApi`), `app/settings/billing/use-charge-poller.ts`, `app/settings/billing/use-step-up.ts`
- purpose: The account, plan, credits and usage for the Hermes Cloud subscription.
- shows: Summary tiles (credits, plan, renewal — the redesign turns them into rows); a **Plan** section with a `CurrentPlanCard` (plan name, price, period, a "View plans" action); a **Payment & credits** section with the payment method in the header, a Buy-credits row (an amount input + a charge flow with a step-up authentication and a poller), an auto-refill row, and a "keep going on credits" toggle; a **Usage** section with per-metric usage bars and the plan name; a notice card for billing warnings; a manage-subscription link to the portal.
- actions: buy credits, set auto-refill, toggle keep-going-on-credits, change plan (jump to Plans), open the billing portal, step up authentication for a charge.
- data: `createBillingApi(requestGateway)` — `billing.state`, `subscription.state`, charge + step-up endpoints; `useBillingState` / `useSubscriptionState` (react-query, 60s cache).
- ios note: Money UI on iOS must use **StoreKit 2 / App Store In-App Purchase** — a Hermes Cloud subscription cannot be sold through the App Store, so this page either becomes "manage your subscription on the web" (a `SFSafariViewController` to the portal) or is dropped from the iOS build.

### Billing › Plans
- desktop files: `app/settings/billing/plans-view.tsx` (`BillingPlansView`, `PlanCard`, `DowngradeConfirm`), `app/settings/billing/billing-amounts.ts` (`clampAmount`, `formatMoney`), `app/settings/billing/tier-art.tsx`
- purpose: The in-app plan catalogue.
- shows: One card per tier with tier artwork, price, feature list and a **Choose** button; a downgrade confirmation flow (`DowngradeConfirm`) when the target tier is lower than the current one; a Back action.
- actions: choose a tier, confirm a downgrade, go back to the overview.
- data: `view.tiers` from `deriveBillingView()` (billing + subscription state).
- ios note: Same StoreKit caveat as the overview — most likely a web-only page reached via `SFSafariViewController`.

---

## Backup & Transfer

### Backup & Transfer
- desktop files: `app/settings/backup-settings.tsx` (`BackupSettings`, `BackupCard`, `TransferCard`), `app/settings/backup-transfer-views.tsx`, `app/settings/backup-palette.ts`
- purpose: Move sessions/config between machines, or into and out of the cloud.
- shows: A **Backup** card (archive the local sessions into a backup file; a progress/phase line — backing up, done, undoing, undone, error); a **Transfer** card (send the backup to another endpoint — a target field, a hint from a `cloud_agent` URL param, an outcome view); the intro line explaining transfer availability.
- actions: start a backup, undo a backup, transfer to another endpoint.
- data: backup/transfer gateway methods (`TransferEndpoint`, `transferAvailable()`).
- ios note: The iOS share sheet makes export trivial (`UIActivityViewController`); import of a Hermes backup file is a document-picker flow. The cloud transfer endpoint has no iOS equivalent.

---

## Plugins

### Plugins overview
- desktop files: `app/settings/plugin-settings.tsx` (`PluginSettingsPane`, `PluginSettingsOverview`, `usePluginSettingsEntries`, `usePluginSettingsRoute`, `pluginSettingsNavChildren`, `PLUGINS_NAV_ICON`)
- purpose: Every installed plugin that ships its own settings page, listed under Settings → Plugins.
- shows: A blurb ("Options that installed plugins add. Each plugin gets its own page…"); a profile scope selector (`SettingsProfileScope` — the agent the plugin belongs to); a **Manage** link to the plugins folder; a "missing plugins" notice; one row per plugin entry with an icon, name, the number of pages it owns, and a chevron; an empty state when no plugin has settings.
- actions: open a plugin's settings page, change the profile scope, open the plugins folder, install a plugin from Git.
- data: `usePluginSettingsEntries()`; `plugin-install-modal.tsx` / `plugin-install-details.tsx` / `plugin-install-run.ts` for the install flow.
- ios note: Plugin settings are desktop-only by nature (plugins are JS bundles). The iOS app should treat plugins as **out of scope** and hide the page entirely.

### Plugin settings page (per plugin)
- desktop files: `app/settings/plugin-settings.tsx` (`PluginSchemaSettingsPage`), `app/settings/plugin-settings-form.tsx`
- purpose: A plugin's own schema-driven settings form.
- shows: The plugin's name and description, then a generated form from the plugin's JSON schema (each field with its label, description, type-appropriate control and default).
- actions: edit and save each field.
- data: plugin-supplied JSON schema via the plugin SDK; `use-plugin-probe.ts` to discover what a plugin exposes.
- ios note: Not ported. The nearest iOS analogue is a "contributed settings" registry the app itself defines.

---

## About

### About › Version & updates
- desktop files: `app/settings/about-settings.tsx` (`AboutSettings`, `AppUpdatesSettings`, `RedesignAbout`, `AppVersionRow`, `GatewayVersionRow`, `PrestageUpdatesRow`, `UpdateRowAction`), `app/settings/update-channel-row.tsx` (`UpdateChannelRow`)
- purpose: App version, update channel and update actions.
- shows: The app version row (desktop version, and a separate Gateway version row); the update channel row (stable / beta); a Check-for-updates action with its result; a prestage-updates row when a staged update is waiting; an "Advanced" disclosure with the full build details.
- actions: check for updates, switch channel, install a staged update, copy the version.
- data: `window.hermesDesktop` update APIs; `servedByHermesCloud()` hides the section on a Cloud-served Webapp.
- ios note: Replace with the App Store's own update mechanism — but iOS apps *cannot* self-update outside the App Store, so this page becomes a version/about screen with a "Check for updates" link to the App Store listing.

### About › Uninstall
- desktop files: `app/settings/about-settings.tsx` (the `uninstall` subpage), `app/settings/uninstall-section.tsx` (`UninstallSection`)
- purpose: Remove the app and its local state.
- shows: What will be deleted (config, sessions, vault); an Uninstall button with a confirm.
- actions: uninstall, cancel.
- data: main-process uninstall; `en_uninstall_section` copy.
- ios note: Replace with the standard "Delete App" flow (iOS has no programmatic uninstall) — the page becomes a "what gets deleted" explainer at most.

---

## Per-agent settings

### Agents directory (the roster page)
- desktop files: `app/agent-settings/directory.tsx` (`AgentDirectory`, `AgentDirectoryGrid`, `AgentNavigation`, `AgentRows`, `RosterFailure`), `app/agent-settings/new-agent-button.tsx` (`NewAgentButton`), `app/agent-settings/landing.ts` (`$lastViewedAgent`, `pickLandingAgent`, `agentPageHref`)
- purpose: The full-page "Agents" surface — every agent on every connected machine.
- shows: A header (title + description) with **Import profile** and **New agent** actions; a search field once there are 9+ agents; a "Your agents" section with a count and a 2-column card grid — each card a 50px orb, the agent's label, and a subtitle (`Default · <gateway>` for the default agent, else the gateway name) with a trailing chevron; an "All agents" section whose single row is "AI accounts & keys — Shared by all your agents. Managed in Settings." with an "Open in Settings" link to `?tab=billing`; a roster-failure card with a Retry.
- actions: search, open an agent, create a new agent, import a profile, jump to billing.
- data: `useAgentRoster()` (`$fleetRoster`); `refreshFleetRoster()`.
- ios note: This is a good phone screen (a searchable grid of agent cards) — but iOS should have **one** agent per phone by default, with multi-agent management kept desktop-side.

### Agent Overview tab
- desktop files: `app/agent-settings/index.tsx` (`AgentSettingsView`, `AgentSettingsContent`, `AgentManagementHeader`, `AgentInstructions`, `AgentBehavior`, `AgentRoutines`, `AgentChannels`, `SettingRow`, `Section`, `ScreenRow`, `RecentPlaceholder`)
- purpose: The agent's home page — identity, behaviour, capabilities and recent work, all in one scrolling page.
- shows: A breadcrumb ("Agents /"), the agent header (name, machine, a Chat button); a tab bar (**Overview · History · Settings**) that collapses to a compact name on scroll; then a two-column grid — **Instructions** (the SOUL.md content, or "Not set", with an Open action), **Behaviour** (the model, and rows for voice / approvals), a **Capabilities** section with counted rows for Tools, Skills, Connectors, Plugins and Schedules (each with the live count and a tap target), **Routines** (the agent's scheduled jobs), **Channels** (messaging platforms configured, plus the Voice row), **Approvals** (the approval mode row), and **Recent** (the last five sessions with timestamps, plus a "View history" link). An error banner with a Retry when any query failed.
- actions: open chat, switch tab, open any sub-page, open a recent session, open the provider settings.
- data: `useAgentPageData(owner, panel)` — config, skills, tools, jobs, messaging, recent sessions, soul, connectors, plugins; `agentCapabilityCounts()` for the counts.
- ios note: On a phone, collapse the two-column grid into one scrolling list of disclosure rows; the count badges are the most useful part of the screen.

### Agent History tab
- desktop files: `app/agent-settings/history.tsx` (`AgentHistory`, `AgentHistoryContent`, `HistoryScope`, `HistoryGroupChats`, `HistorySelectionBar`, `HistoryFilterChips`, `HistoryFilterPopover`, `HistoryRowChips`, `HistoryRows`, `HistorySummary`, `HistoryLastActive`, `HistoryOutcome`, `HistorySkeletonRows`), `app/agent-settings/history-dialogs.tsx` (`HistoryPreview`, `HistoryRename`, `HistoryDeleteDialog`, `HistoryCleanupDialog`, `HistorySourceChoices`, `HistoryItemList`, `HistorySkippedCallout`), `app/agent-settings/history-data.ts`, `app/agent-settings/history-copy.ts`
- purpose: The agent's session history, with bulk management.
- shows: A scope bar (source: desktop / gateway / all; archived on/off) with filter **chips** and a filter **popover**; a search field; session rows grouped by date with per-row chips (group chat, pinned, running) and a "last active" relative time; a **selection bar** with Pin / Archive / Delete / Clear when rows are selected; a **summary** row with a Cleanup action; a **preview** sheet for one session; a rename dialog; a delete dialog; a cleanup dialog with criteria; a "skipped callout" for sessions the filter excluded; an outcome banner after a delete.
- actions: search, filter by source/archive, select rows, pin, archive, delete, bulk clean up, preview, rename, open a session, open a group chat.
- data: `getHistoryPage(owner, filters, pageParam)` — an infinite query over `/api/profiles/sessions`; `getHistoryRunning(owner)` polled every 10s; `deleteSession`, `setSessionArchived`, `setSessionPinned`.
- ios note: The bulk-selection bar is the hard part on a phone — use swipe actions for single-row operations and a "Select" mode for bulk.

### Agent Settings shell (rail + section picker)
- desktop files: `app/agent-settings/settings-editor.tsx` (`AgentSettingsEditor`, `AgentSettingsEditorContent`, `AgentSettingsNavigation`, `AgentSettingsSectionPicker`, `AgentSettingsHeading`), `app/agent-settings/settings-copy.ts`, `app/agent-settings/settings-counts.ts`
- purpose: The agent's own Settings tab — a 17-section rail grouped into five headings.
- shows: A left nav rail with five groups — **agent** (General, Instructions), **behavior** (Model, Chat, Memory, Voice), **capabilities** (Tools, Skills, Plugins, Messaging, Schedules), **access** (Safety, Browser, Providers), **runtime** (Workspace, Limits) — each button carrying a live count badge where one exists (e.g. "Tools 13", "Skills 8"); a **section picker** dropdown listing every section as "group › section"; the section heading with a one-line summary.
- actions: switch section, open a section from the picker.
- data: `AGENT_SETTINGS_PAGES` / `AGENT_SETTINGS_GROUPS` in `settings-routes.ts`; `resolveAgentSettingsSection(params)` maps the URL to a section; `agentCapabilityCounts()` for the badges.
- ios note: On a phone the 17-section rail becomes a single grouped list pushed from the agent's Settings tab — 17 screens is a lot; consider merging Behavior and Access.

### Agent › General
- desktop files: `app/agent-settings/settings-general.tsx` (`AgentGeneralSettings`, `AgentSettingsGroup`, `AgentColorSwatches`, `PortalColorSwatches`, `PortalAvatarRow`), `app/agent-settings/overview-actions.tsx` (`AgentOverviewActions`), `app/agent-settings/default-agent.ts` (`useDefaultAgent`), `app/agent-settings/agent-dialogs.tsx` (`useAgentDialogs`, `AgentDialog`)
- purpose: The agent's identity and lifecycle.
- shows: **Identity** group — the name row (a 220px field in the redesign that opens the rename dialog; classic shows a Rename button), a colour swatch row (six of twelve profile hues), an avatar row (redesign; PNG/JPEG/WebP/GIF up to 15 MB). **Profile** group — the profile folder path with a Copy-path action, an "Edit keys" button that jumps to the agent's Providers page, and a **Default agent** switch (locked on for the default agent; set-only, another agent takes it over). **Manage** group — Duplicate and Delete (destructive; hidden for the default agent).
- actions: rename, recolour, set an avatar, copy the path, edit keys, make default, duplicate, delete.
- data: `getProfiles(owner)` (react-query `agentProfilesQuery`); `updateProfileSoul`, `default-agent.ts` mutations; `refreshProfiles()` + `refreshFleetRoster()` after each change.
- ios note: The avatar picker maps to `PhotosPicker`; colour swatches are free. The profile *folder path* is meaningless on a phone — replace with a "working folder" or drop it.

### Agent › Instructions (SOUL.md)
- desktop files: `app/agent-settings/settings-general.tsx` (`AgentInstructionsSettings`, `EMPTY_AGENT_INSTRUCTIONS_DRAFT`, `AgentInstructionsDraftContext`)
- purpose: Edit the agent's persona file.
- shows: A "SOUL.md" heading with a description; a full code editor (`CodeEditor`) pre-filled with the file content; a footer with the character count (`SOUL.md · N characters`) and a Save button; a "not found" message when the file does not exist; an inline error on save failure.
- actions: edit the text, save, reload.
- data: `getProfileSoul(profile, owner)` / `updateProfileSoul(profile, text, owner)`; the draft is kept in a context so a section switch does not lose edits.
- ios note: A plain `TextEditor` with a monospace font; the character counter is a cheap, useful addition.

### Agent › Model
- desktop files: `app/agent-settings/settings-editor.tsx` (the `configSection` branch with `agentModel`), `app/settings/model-settings.tsx`, `app/settings/config-settings.tsx`
- purpose: This agent's model, rendered with the agent layout.
- shows: `ModelSettings` in agent layout (`agentLayout`), with the fallback-providers card pinned as the page footer; the auxiliary/MoA sections collapsed behind an "Advanced" disclosure.
- actions: as the global Model page, scoped to the agent.
- data: config writes scoped to the agent's profile (`writeScope`).
- ios note: Same picker sheet as the global page; scope the write to the agent's profile key.

### Agent › Chat
- desktop files: `app/settings/config-settings.tsx` (`agentModel` / `compactAgent` path, `AgentConfigFields`), `app/agent-settings/agent-config-fields.tsx` (`AgentConfigFields`)
- purpose: This agent's chat behaviour.
- shows: The chat fields (`display.personality`, `timezone`, `display.show_reasoning`) rendered by `AgentConfigFields` with per-agent label overrides; the provider status card filed under Advanced.
- actions: set personality / timezone / reasoning display.
- data: config writes scoped to the agent's profile.
- ios note: Same as the global Chat page but agent-scoped.

### Agent › Memory
- desktop files: `app/settings/config-settings.tsx` (the `compactAgent && activeSectionId === 'memory'` branch), `app/settings/memory/memory-layers.tsx`
- purpose: This agent's memory layers.
- shows: The memory field rows plus the `MemoryLayersSlot` passed as `advancedExtra` (the layer-status card) rather than rendered separately.
- actions: toggle layers, set limits, pick a provider.
- data: `getMemoryStatus()`; `memory.*` config fields scoped to the agent.
- ios note: Same as the global Memory page, agent-scoped.

### Agent › Voice
- desktop files: `app/settings/config-settings.tsx` (voice fields under `compactAgent`), `app/settings/voice-provider-fields.tsx`
- purpose: This agent's voice settings.
- shows: The voice fields with agent-specific label overrides (`agentRows[key]`), the `voice.voice_chat_mode` control rendered as a **segmented** control in the agent layout, and the agent's voice-mode description copy.
- actions: set voice mode, transcription and speech options.
- data: `voice.*` config fields scoped to the agent.
- ios note: The segmented voice-mode control is the agent-layout difference worth replicating.

### Agent › Tools
- desktop files: `app/agent-settings/settings-editor.tsx` (`AgentCapabilitiesSettings`, `AgentToolKeys`), `app/capabilities/toolsets/toolsets-data.ts` (`enabledToolsetSummary`)
- purpose: The capabilities tab pinned to the **Tools** panel.
- shows: `CapabilitiesView` embedded with `fixedMode="toolsets"` and `installedPluginsOnly` — the list of toolsets with their enable switches; an "Advanced" disclosure that opens the Tools-Advanced page; `AgentToolKeys` — this agent's tool-scoped API keys.
- actions: enable/disable a toolset, open the advanced page, set a tool API key.
- data: toolset list from the capabilities API; `getEnvVars` for the keys.
- ios note: Same as the global Tools page but bound to one agent — on iOS this becomes the agent's capability list (Files / Photos / Calendar / Location).

### Agent › Tools — Advanced
- desktop files: `app/agent-settings/settings-editor.tsx` (the `tools-advanced` section), `app/settings/config-settings.tsx` (`activeSectionId="advanced"`, `subpage="tools"`)
- purpose: The same Tools page with the advanced disclosure expanded — `toolsets` and `agent.tool_use_enforcement` as config fields.
- shows: The `toolsets` field and the `agent.tool_use_enforcement` select, above the embedded capabilities list.
- actions: set the toolset set, set enforcement.
- data: config fields scoped to the agent.
- ios note: Merge with the agent Tools page — one screen, one disclosure.

### Agent › Skills
- desktop files: `app/agent-settings/settings-editor.tsx` (`AgentCapabilitiesSettings` with `capability="skills"`), `app/capabilities/` skills view
- purpose: The capabilities tab pinned to **Skills**.
- shows: `CapabilitiesView` embedded with `fixedMode="skills"` — the skill list with per-skill enable switches and the enabled-skill count in the heading summary.
- actions: enable/disable a skill.
- data: the skills API (`SkillInfo[]`).
- ios note: Skills are markdown/prompt bundles — they *can* port to iOS even if plugins cannot; treat them as first-class content, not plugins.

### Agent › Plugins
- desktop files: `app/agent-settings/settings-editor.tsx` (`AgentCapabilitiesSettings` with `capability="plugins"`), `app/agent-settings/settings-copy.ts`
- purpose: The capabilities tab pinned to **Plugins**.
- shows: `CapabilitiesView` embedded with `fixedMode="plugins"` — the plugin list for this agent with a count in the heading summary.
- actions: enable/disable a plugin.
- data: the plugins API.
- ios note: **Do not port.** Plugins are JS bundles; the iOS app has no plugin runtime.

### Agent › Messaging
- desktop files: `app/agent-settings/settings-editor.tsx` (the `section === 'messaging'` branch), `app/agent-settings/index.tsx` (`AgentChannels`, `AgentChannelWarnings`)
- purpose: The messaging channels this agent can be reached on (Telegram, Discord, Slack, iMessage…).
- shows: `MessagingView` embedded (`agent-settings-messaging`); channel warning banners on the Overview when a channel is configured but broken.
- actions: connect/disconnect a channel, set its credentials.
- data: `getAgentMessaging(owner)` → `/api/messaging/platforms`; `MessagingPlatformsResponse`.
- ios note: Messaging platforms are *server-side* config — the iOS app does not need this page unless it edits channels remotely.

### Agent › Schedules
- desktop files: `app/agent-settings/settings-editor.tsx` (the `section === 'schedules'` branch), `app/agent-settings/index.tsx` (`AgentRoutines`)
- purpose: This agent's recurring routines (cron jobs).
- shows: The routine list — each job's name, schedule expression, enabled state and next run; controls to create, pause, edit and delete a job.
- actions: create, pause/resume, edit, delete a routine; jump to the global cron page.
- data: `getAgentRoutines(owner)` → `/api/cron/jobs`; `saveAgentRoutine(owner, values, id)`.
- ios note: iOS background execution is unreliable for schedules — this page should say "schedules run on the gateway", which is a real product decision, not a porting detail.

### Agent › Safety
- desktop files: `app/settings/config-settings.tsx` (the `configSection === 'safety'` branch, `agentRows` overrides)
- purpose: This agent's approvals and privacy settings.
- shows: The safety fields (`approvals.mode`, `approvals.timeout`, `approvals.mcp_reload_confirm`, `command_allowlist`, `security.redact_secrets`, `security.allow_private_urls`, `checkpoints.enabled`) with agent-specific labels and descriptions.
- actions: set the safety fields.
- data: config fields scoped to the agent.
- ios note: Same as global Safety, agent-scoped.

### Agent › Browser
- desktop files: `app/agent-settings/settings-editor.tsx` (the `section === 'browser'` branch), `app/settings/vault-settings.tsx` (`VaultSettings`), `app/settings/browser-real-profile-panel.tsx` (`BrowserRealProfilePanel`)
- purpose: The browser tool for this agent — the vault that fills it, plus the browser config.
- shows: The **vault** first (saved credentials and password-manager sources) rendered by `VaultSettings`, then an "Advanced" disclosure containing `BrowserRealProfilePanel` (real browser profile) and the browser `network` sub-page (`browser.allow_private_urls`, `browser.auto_local_for_private_urls`).
- actions: manage vault entries, unlock sources, toggle the real profile, set private-URL rules.
- data: `vault.*` gateway methods; `browser.*` config fields scoped to the agent.
- ios note: The vault part ports; the real-browser-profile part does not.

### Agent › Providers
- desktop files: `app/agent-settings/settings-editor.tsx` (`AgentProviderSettings`), `app/settings/providers-settings.tsx` (`ProvidersSettings`)
- purpose: This agent's model providers.
- shows: The Providers page's Accounts / API keys views (`PROVIDER_SECTIONS = ['accounts', 'keys']`) with the agent as the scope; "Local" jumps out to the global `?tab=providers&pview=local` page.
- actions: connect a provider, paste a key, disconnect.
- data: `listOAuthProviders()`, `disconnectOAuthProvider()`; `getEnvVars`/`setEnvVar` scoped to the agent's profile.
- ios note: iOS should probably have **one global** provider/account set rather than per-agent keys — but the desktop supports both; decide early.

### Agent › Workspace
- desktop files: `app/settings/config-settings.tsx` (the `configSection === 'workspace'` branch)
- purpose: This agent's working directory and shell settings.
- shows: The workspace fields (`terminal.cwd`, `desktop.repo_scan_*`, `code_execution.mode`, `terminal.persistent_shell`, `terminal.env_passthrough`, `file_read_max_chars`).
- actions: set the workspace fields.
- data: config fields scoped to the agent.
- ios note: The cwd row maps to an iOS folder bookmark; repo scan and shell rows do not port.

### Agent › Limits
- desktop files: `app/agent-settings/settings-editor.tsx` (the `limits` section → `config: 'advanced'`), `app/settings/config-settings.tsx`
- purpose: This agent's runtime limits.
- shows: The Advanced section's **runtime** sub-page (`agent.max_turns`, `agent.api_max_retries`, `agent.service_tier`); the legacy `tab=agent:limits` link only resolves when `page` is one of `runtime`, `terminal` or `output`, so Limits is the runtime sub-page only.
- actions: set the limits.
- data: config fields scoped to the agent.
- ios note: Small and useful on a phone — keep it as a row group, not a page.

### Agent create / duplicate / rename / delete dialogs
- desktop files: `app/agent-settings/agent-dialogs.tsx` (`AgentDialog`, `useAgentDialogs`, `AgentDialogTarget`), `app/agent-settings/new-agent-dialog.tsx` (`NewAgentDialog`), `app/agent-settings/new-agent-button.tsx` (`NewAgentButton`), `plugins/hermes-bots/create-dialog.tsx` (`CreateAgentDialog`), `plugins/hermes-bots/edit-profile-dialog.tsx` (`EditProfileDialog`)
- purpose: Create a new agent, duplicate one, rename one, delete one.
- shows: A create form (name, machine); a rename form (name — and a display-name field that keeps the profile name); a delete confirm with the agent's name and folder.
- actions: create, duplicate, rename, delete; the window follows a renamed agent to its new name.
- data: `getProfiles(owner)`; `refreshProfiles()` + `refreshFleetRoster()` after every change.
- ios note: Creation is the onboarding's job on iOS ("create your agent"); rename/delete can live in the agent's General page as rows.

---

## Onboarding and first run

### First-run setup choice
- desktop files: `components/desktop-install-overlay.tsx` (the setup-choice stage), `components/onboarding/surface.tsx` (`OnboardingSurface`)
- purpose: The first screen after launch: install Hermes locally, or connect to a gateway you already run.
- shows: A branded card with the **BrandMark** and three doors: *Install Hermes locally* ("Download Hermes, create its Python environment, and run the backend on this computer"), *Use Hermes on this computer* ("A Hermes runtime is already installed here — start it with one click"), *Connect to existing Hermes* ("Use a remote backend with a session token or browser sign-in. No local install will start."); plus an install-stage list (Pending / Installing / Done / Skipped / Failed) with the install command and a copy button, a "view install docs" link and a retry.
- actions: install locally, use the bundled runtime, connect to an existing gateway, retry, copy the install command.
- data: `window.hermesDesktop` install APIs; `t.install.*` copy.
- ios note: On iOS there is no local install — the first screen is a single choice: **connect to a gateway** (URL or sign-in) or **use Hermes Cloud**. Do not port the install stages.

### First-run remote setup (Connect to existing Hermes)
- desktop files: `components/remote-setup/first-run.tsx` (`FirstRunRemoteSetup`), `components/remote-setup/fields.tsx` (`RemoteSetupFields`), `components/remote-setup/use-remote-setup.ts` (`useRemoteSetup`), `components/remote-setup/use-remote-probe.ts` (`useRemoteProbe`), `components/remote-setup/use-remote-oauth.ts` (`useRemoteOAuth`), `components/remote-setup/use-remote-connection-test.ts` (`useRemoteConnectionTest`), `components/remote-setup/../webapp-oauth-paste-field.tsx` (`WebappOauthPasteField`)
- purpose: Enter a gateway URL and authenticate to it.
- shows: A **Gateway URL** field (placeholder `https://gateway.example.com/hermes`); a live probe line ("Detecting gateway authentication…") and a probe error; then the **Authentication** field, which is rendered differently per detected mode — a Sign in button (password or "Sign in with <provider>"), a **Connected** pill plus Sign out, or a **Session token** password field (placeholder "Paste session token" / "Existing token …"); an OAuth paste field; inline error/success text; buttons **Test connection** and **Apply remote**, plus **Back to setup**.
- actions: type a URL, test the connection, sign in, paste a token, apply, go back.
- data: `useRemoteSetup()` — probe (`/api/…` reachability + auth-mode detection), OAuth sign-in, token mode; `window.hermesDesktop.applyConnectionConfig(payload)` to commit.
- ios note: **This is the natural first-run screen for iOS.** Keep the probe-then-authenticate flow; use `ASWebAuthenticationSession` for the OAuth path and the Keychain for the token.

### Onboarding provider picker
- desktop files: `components/onboarding/index.tsx` (`Picker`, `API_KEY_OPTIONS`, `FEATURED_ID`, `NOUS_FALLBACK`, `SHOW_ALL_KEY`), `components/onboarding/providers.tsx` (`ProviderRow`, `FeaturedProviderRow`, `KeyProviderRow`, `FireworksProviderRow`, `OpenRouterProviderRow`, `LocalModelsProviderRow`, `FreeTierTag`, `ConnectedTag`, `sortProviders`, `providerTitle`)
- purpose: Choose which provider to sign in with on first run.
- shows: A **featured** Nous Portal row at the top, then rows for Fireworks, OpenRouter, Local Models and a "bring your own key" option, each with a name, a one-line pitch, a **Free tier** tag and a **Connected** tag; a "show all" toggle once the featured set is exhausted; a **Choose later** link.
- actions: pick a provider (starts that OAuth flow), show all providers, choose later, paste an API key instead.
- data: `onboarding.providers` from the gateway's OAuth provider list; the picker launches the OAuth flow.
- ios note: A plain list with the same tags — this screen ports almost unchanged, with `ASWebAuthenticationSession` for the OAuth leg.

### Onboarding API key form
- desktop files: `components/onboarding/index.tsx` (`ApiKeyForm`, `KeyFormStep`, `ChooseLaterLink`)
- purpose: Paste a provider API key instead of signing in with OAuth.
- shows: A provider name, a masked key field, a hint about where to find the key, and a "choose later" link.
- actions: paste a key, submit, choose later.
- data: `startManualOnboarding(null, scope)` / the onboarding gateway method that stores the key.
- ios note: Straightforward — a secure text field writing to the Keychain.

### Onboarding OAuth flow (device code)
- desktop files: `components/onboarding/flow.tsx` (`FlowPanel`, `DeviceCode`, `CodeBlock`, `FlowFooter`, `CancelBtn`, `Status`)
- purpose: Sign in to a provider by pasting a code from the browser.
- shows: Status lines for *starting sign-in* and *verifying code*; a **device code** block (the user code, a copy button, a link to the verification URL, a spinner and "waiting for authorization"); a **paste auth code** step with a numbered instruction list (open the browser → authorize → copy the code), a code input, a "reopen auth page" link, Cancel and Continue; a **CLI-command** variant for providers whose sign-in runs a shell command (`external_pending`) with a copyable command block and a "I'm signed in" button; a **Connected — picking your model** status; an error state with the message, a **Details** disclosure, and three recovery actions (*Pick a different provider*, *Use an API key instead*, *Try again*).
- actions: copy the device code, paste the auth code, open the verification page, cancel, retry, fall back to an API key.
- data: the onboarding flow state machine (`onboarding.flow.status`) driven by gateway methods `onboarding.start` / `onboarding.submitCode` / `onboarding.poll`.
- ios note: The device-code and paste-code flows work fine on iOS (they are browser-based). The CLI-command variant does not — hide it and offer the API-key path instead.

### Onboarding model confirmation ("you're in")
- desktop files: `components/onboarding/flow.tsx` (`ConfirmingModelPanel`), `components/onboarding/index.tsx` (`finalizeOnboarding`, the `bare` surface)
- purpose: The last screen before the app opens: confirm which model will answer.
- shows: A bare, centered panel (no card chrome) naming the model, a **Begin** button, and a signed-in confirmation (`SignedInLines` with the account email and handoff), plus a `ProviderAccountNotice`.
- actions: Begin (dissolves the overlay and finalises the onboarding), go back.
- data: `confirmOnboardingModel(ctx)`; `onboarding.flow` in the `confirming_model` state.
- ios note: Keep it — it is the "your agent is ready" moment. Add a final notification-permission request here (the desktop asks later).

### Free tier ready panel
- desktop files: `components/onboarding/index.tsx` (`FreeTierReadyPanel`)
- purpose: The one-time welcome when the free tier is what serves the user.
- shows: The route, the model and the price, plus the two ways out — a real account, or a provider of their own — neither as the default.
- actions: dismiss, choose a provider, sign up.
- data: `$freeTierStatus`; `ackFreeTierIntro(ctx)`.
- ios note: A good "here's what you get for free" screen; make it an App Store-friendly pitch.

### Setup guide — model step
- desktop files: `components/onboarding/guide.tsx` (`SetupGuide`, `ModelReadiness`, `SetupGuideOffer`), `components/onboarding/free-tier-setup-notice.tsx` (`FreeTierSetupNotice`, `setupFailureCopy`)
- purpose: The guided setup's model step — check that a model is ready, or provision the free one.
- shows: A dialog ("Set up Hermes") with the model heading; a readiness status (checking / ready + the model name / the reason it is not ready, e.g. "a provider is needed"); a setup-failure notice with a per-failure-code explanation; a "free tier unavailable" note; buttons **Use the free model** (provisions), **Choose providers**, **Check again**; a Back and a **Finish** (disabled until ready) plus a **Skip** footer.
- actions: provision the free tier, open the provider picker, re-check readiness, finish, skip.
- data: `evaluateRuntimeReadiness(request)`, `free_tier.status`, `free_tier.provision`, `free_tier.ack_notice`, `shared_metrics.status`.
- ios note: This is a good shape for an iOS "Get started" flow — a readiness check with one primary button.

### Setup guide — preferences step
- desktop files: `components/onboarding/guide.tsx` (the `step === 'preferences'` branch)
- purpose: The guided setup's first step — appearance and privacy.
- shows: An **Appearance** group with Light / Dark / System buttons (the current one pressed); a privacy paragraph; and, when the consent is undecided, a **shared metrics** group with "Share" / "Off" choices.
- actions: pick the appearance mode, answer the metrics consent, Continue, Skip.
- data: `applyAppearance({ mode })`; `answerSharedMetricsOffer(request, choice, ownerKey)`; `shared_metrics.status`.
- ios note: Keep, and ask the notification permission here too — that is the natural iOS moment for it.

### Setup guide offer (resume card)
- desktop files: `components/onboarding/guide.tsx` (`SetupGuideOffer`)
- purpose: A corner card offering to resume an interrupted setup.
- shows: A small popover card with the guide's title, the scope (`connection / profile`), an error or an "upgrade required" message, a **Resume** (or **Retry**) button, and a close button.
- actions: resume, retry, dismiss.
- data: `resumeOnboarding()`; `$guideRecovery`.
- ios note: A banner on the home screen is the phone equivalent.

### Onboarding chat intro
- desktop files: `components/onboarding/first-run/intro.ts` (`$introCopy`, `$introView`, `startIntro`, `openIntro`, `failIntro`, `leaveIntro`, `leaveIntroOnLayout`), `components/onboarding/first-run/kickoff.ts` (`firstRunIntro`), `components/onboarding/first-run/assembly.ts` (`openDemoLayout`, `assembleChatOnboarding`, `endChatOnboardingSolo`, `keepChatOnboardingLayout`, `$chatOnboardingThreadIds`), `components/onboarding/first-run/intro-copy.tsx`
- purpose: The scripted opening over an empty onboarding chat — the copy types out, springs up, and is replaced by the backend's first assistant row.
- shows: Centred intro copy over a demo layout; the thread is hidden while the copy plays (`$introHoldsThread`); the boot overlay holds until `onboarding.start` answers; a "skip setup" exit appears if the start exceeds the boot budget.
- actions: (automatic) type the copy, land it, hand off to the backend, skip setup.
- data: `onboarding.start` gateway method; `$introView` / `$introCopy` / `$introTurnSent` stores; `TIP_CATALOG` for the tutorial tips.
- ios note: The intro chat is a strong iOS first-run: it teaches by doing. Port the copy animation as a simple typing effect.

### Onboarding end — local model offer
- desktop files: `components/onboarding/onboarding-end.tsx` (`OnboardingEnd`)
- purpose: After onboarding settles, offer to set up a local model — only on a machine that can run one.
- shows: A dialog naming the model and its size ("… 4.2 GB"); buttons **Not now** and **Set up**.
- actions: dismiss, jump to `?tab=providers&pview=local`.
- data: `readLocalSetupEligibility()` / `readConnectedLocalSetupEligibility()`; `$localModelOfferPending`.
- ios note: **Do not port** — an iPhone cannot run a local model.

---

## Theme picker (in-chat set_theme tool)

### Accent picker card
- desktop files: `components/assistant-ui/theme-picker/accent-picker-card.tsx` (`AccentPickerCard`), `components/assistant-ui/theme-picker/look-preview.ts` (`useLookPreview`, `LiveLook`)
- purpose: The accent-colour picker the assistant shows when the user asks it to restyle the app.
- shows: The eight accent swatches for the current mode (Nous blue is "the theme's own accent"), plus a **custom colour well**; a click previews the accent live (`look.stage`) and **Continue** commits it (`look.commit`).
- actions: pick an accent, enter a custom hex, preview, continue, cancel.
- data: `accentsFor(renderedMode === 'dark')`, `NOUS_ACCENT`, `CUSTOM_ACCENT_PREFIX` from `@/themes/accents`; the staged pick is held in `$themePicks` and answered back to the tool.
- ios note: A neat "let the AI restyle the app" moment — port the swatch row; the live preview becomes a snapshot image of the chat screen.

### Layout picker card
- desktop files: `components/assistant-ui/theme-picker/layout-picker-card.tsx` (`LayoutPickerCard`, `FIRST_RUN_LAYOUTS`), `components/assistant-ui/theme-picker/look-preview.ts`
- purpose: The layout picker for the same tool — pick the app's pane arrangement.
- shows: Two preset cards — **basic** (`sidebar-left`) and **elite** (`terminal-deck`) — each with a live `TreeThumbnail` preview of the panes the layout opens, the name and a one-line description; a click stages the layout, **Continue** answers with the preset id.
- actions: preview a layout, choose it, cancel.
- data: `LAYOUTS_AREA` contributions (`useContributions`), `$activePresetId`, `layoutPickOpens`, `layoutPresetResting`.
- ios note: The desktop's multi-pane layouts have no phone equivalent; the iOS picker should offer phone-relevant layouts (chat only / chat + terminal sheet / chat + files sheet).

### Theme receipt
- desktop files: `components/assistant-ui/theme-picker/theme-tool.tsx` (`ThemeReceipt`, `ThemeTool`), `components/assistant-ui/theme-picker/args.ts` (`SET_THEME_TOOL`, `setThemeCall`)
- purpose: The one-line summary shown after a `set_theme` call settles.
- shows: "Accent: <name>" with a colour dot, "Mode: Light / Dark / System", "Layout: <preset title>"; or an italic "no pick" line when the card closed without a choice.
- actions: none (it is a receipt).
- data: `AppliedAppearance` from the tool result (`result.applied` / `result.picked`).
- ios note: Cheap to port — a small `HStack` of chips.

---

## Count summary

- Global settings top-level views: 17 (Model, Chat, Appearance, Workspace, Safety, Browser, Passwords & Logins, Notifications, Billing, Providers, Gateways, Web Access, Keyboard Shortcuts, Tools & Keys, Sessions, Backup & Transfer, Plugins, About)
- Global settings sub-pages: 30 (Model 5, Chat 2, Appearance 6, Workspace 3, Safety 3, Browser 2, Memory 2, Voice 3, Advanced 5, Gateways 3, Providers 4, Tools & Keys 2, Vault 2, Notifications 2, Keybinds 3, Sessions 2, Billing 2, About 2, plus the Memory-provider config panel)
- Per-agent settings routes: 17 (General, Instructions, Model, Chat, Memory, Voice, Tools, Tools-Advanced, Skills, Plugins, Messaging, Schedules, Safety, Browser, Providers, Workspace, Limits) + Agent Overview tab + Agent History tab + Agents directory + 4 agent dialogs
- Onboarding and first-run surfaces: 15 (setup choice, remote setup, provider picker, API key form, OAuth flow, model confirmation, free-tier panel, setup-guide model step, setup-guide preferences step, setup-guide offer, chat intro, onboarding-end local model offer, skip, preparing/boot, surface chrome)
- Theme picker surfaces: 3 (accent picker, layout picker, receipt)
