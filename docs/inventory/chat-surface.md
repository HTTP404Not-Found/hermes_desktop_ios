# Hermes Desktop — Chat Surface Screen Inventory (for iOS port)

Source: `/Users/you/Documents/hermes_ios/.reference/hermes-agent/apps/desktop/src`
All paths below are relative to that `src/` root.

---

## Chat transcript pane

### Chat transcript (thread message list)
- desktop files: `components/assistant-ui/thread/list.tsx`, `components/assistant-ui/thread/index.tsx`, `app/chat/index.tsx` (`ChatView`, `ChatViewContent`, `ChatRuntimeBoundary`), `app/chat/transcript-window.tsx`, `app/chat/history-window.ts`
- purpose: The scrolling conversation surface — every user turn, assistant turn, reasoning block and tool row for the open session.
- shows: Grouped message rows separated by date dividers (`SidebarDateDivider` style buckets); a per-message timestamp (`TimelineTimestamp`); a sticky prompt clip (`use-sticky-prompt-clip`); a "Show earlier" / backfill affordance when older transcript pages exist; a scroll-to-bottom floating button (`app/chat/scroll-to-bottom-button.tsx`); a left **Timeline rail** (`components/assistant-ui/thread/timeline-rail.tsx`) that lets you jump to a turn by index; a `Resume exhausted` error overlay with a manual Retry when the bounded auto-retry gives up (`app/chat/resume-exhausted-overlay.tsx`); the "show earlier" live-tail paging from `use-transcript-edge-paging.ts`; a hidden-transcript render budget (`HIDDEN_TRANSCRIPT_RENDER_BUDGET = 40`) that trims rows in inactive panes.
- actions: scroll, jump to a turn via the timeline rail, page older messages in, edit a user turn, regenerate an assistant turn, copy a message, react to a message, branch a message into a new chat.
- data: `@/api/sessions` — `getSessionMessages`, `getOlderSessionMessages`, `getAllSessionMessages`, `getLatestSessionMessages`; live deltas via the gateway JSON-RPC stream (`app/session/hooks/use-message-stream/`) and `app/chat/runtime-repository.ts`.
- ios note: A single `List`/`LazyVStack` with a section per turn group; keep the transcript windowing idea (render only the last N rows) because transcripts are long, and port the timeline rail as a draggable scrubber on the right edge.

### Assistant message
- desktop files: `components/assistant-ui/thread/assistant-message.tsx`, `components/assistant-ui/thread/message-parts.tsx`, `components/assistant-ui/thread/status.tsx`, `components/assistant-ui/thread/response-group.tsx`
- purpose: Renders one assistant turn: markdown text, reasoning, tool calls, and the settled/streaming status line.
- shows: Markdown body (shiki-highlighted code blocks via `components/chat/shiki-block.tsx`); a **Reasoning accordion** (`ReasoningGroup` / `ReasoningTextPart`, collapsible, hidden entirely when `$showReasoning` is off); tool rows (see Tool rendering below); per-part status rows; the "thinking/speaking/transcribing/muted/listening" conversation status pill; `AgentDeliveryNotice` for messages relayed from a subagent; a "content refused" block; plugin cards (`plugin-card.tsx`); inter-agent collapse markers.
- actions: expand/collapse reasoning, copy the response, scroll to top of the turn.
- data: assistant-ui runtime fed from `app/chat/runtime-repository.ts`; message parts shaped by `lib/chat-messages/parts.ts`.
- ios note: Model each part (reasoning / text / tool) as a separate SwiftUI row inside a `VStack`; markdown + syntax highlighting must be re-implemented in Swift (no Shiki) — budget for a small highlighter.

### User message (with edit + branch)
- desktop files: `components/assistant-ui/thread/user-message.tsx`, `components/assistant-ui/thread/user-message-text.tsx`, `components/assistant-ui/thread/user-message-edit-composer.tsx`, `components/assistant-ui/thread/user-message-edit-drop-staging.tsx`, `app/chat/composer/user-edit-composer.tsx` (edit composer owner)
- purpose: A user turn, with inline editing that rewrites the conversation from that point.
- shows: The prompt text; a hover timestamp; a status dot; inline **reference chips** (`@file:`, `@folder:`, `@url:`, `@image:`, `@tool:`, `@git:`) rendered as non-editable chips; an edit affordance that stages the edited text and drops it into the shared composer.
- actions: edit the message (restores the text into the composer and creates a branch), copy, react, branch into a new chat.
- data: `app/session/hooks/use-prompt-actions/rewind.ts` + `branch-boundary.ts`; `prompt.submit` with `edit` truncation key.
- ios note: Editing a past message on a phone is a big interaction — port it as "edit → composer prefilled → send creates a branch", with a confirm step.

### System message
- desktop files: `components/assistant-ui/thread/system-message.tsx`
- purpose: Non-conversational notices inserted into the transcript (session resumed, compaction, mode changes).
- shows: A muted centered line of text.
- actions: none beyond scrolling.
- data: part of the assistant-ui message stream.
- ios note: A simple centered footnote style; keep it visually quiet.

### Reasoning accordion
- desktop files: `components/assistant-ui/thread/message-parts.tsx` (`ReasoningGroup`, `ReasoningTextPart`), `components/assistant-ui/thread/timeline-data.ts`
- purpose: Collapsible model "thinking" block, separate from the answer.
- shows: A disclosure header ("Thinking"/"Reasoning" + duration) over the raw reasoning text; a global toggle to hide all reasoning.
- actions: expand/collapse; toggle globally.
- data: reasoning part of the message stream; effort level from `@/api/models` / `session.info`.
- ios note: A `DisclosureGroup` inside the assistant turn — collapses by default on phone.

### Message reactions
- desktop files: `components/assistant-ui/thread/message-reactions.tsx` (`ReactionPicker`, `ReactionBadge`), `components/assistant-ui/thread/use-message-reactions.ts`
- purpose: Emoji reactions attached to a message.
- shows: A row of reaction badges under the message; a full emoji picker (`FullEmojiPicker`, emojibase assets at `./emojibase`).
- actions: add/remove a reaction; pick from the picker.
- data: emoji picker assets bundled locally; persistence via a gateway method (see `use-message-reactions.ts`).
- ios note: Use the system emoji keyboard or a small bundled picker; reactions are cheap to add and cheap to skip.

### Timeline rail (turn jump)
- desktop files: `components/assistant-ui/thread/timeline-rail.tsx`, `components/assistant-ui/thread/timeline-index.ts`, `components/assistant-ui/thread/timeline-position.ts`
- purpose: A side strip that maps the transcript's turns so the user can jump to one.
- shows: One tick per turn, the active one highlighted; a loading marker while a turn streams.
- actions: tap a tick to scroll that turn into view.
- data: derived from the message list, plus `components/assistant-ui/thread/timeline-history.ts`.
- ios note: A vertical scrubber pinned to the right of the transcript; it is the cheapest possible "jump to turn" affordance on a phone.

---

## Tool rendering

### Tool row (generic disclosure)
- desktop files: `components/assistant-ui/tool/fallback.tsx` (`ToolEntry`, `ToolRun`, `ToolRunHeader`, `ToolGroupSlot`), `components/assistant-ui/tool/fallback-model/index.ts` (`buildToolView`, `toolMeta`, `toolStatus`, `toolSubtitle`, `toolDetailText`, `toolCopyPayload`, `TOOL_META`), `components/assistant-ui/tool/fallback-model/types.ts`
- purpose: The one collapsible row that renders every tool call, unless a specialised renderer claims it.
- shows: A glyph (`globe`, `terminal`, `file`, `edit`, `search`, `brain`, `eye`, `question`, `watch`, `tools`, `file-media`); a title built from `TOOL_META` (e.g. "Reading file.txt", "Ran npm test"); a **count label** ("3 results", "12 files"); a **duration label**; a status colour (`success` / `error` / `warning` / `notice` / `running`); a **diff stat** for file edits (`+12 −3`); a timestamp; an expanded body with the detail payload; a Copy button in the expanded body's top-right; a dismiss (×) that clears a settled row.
- actions: expand/collapse the row, copy the output/command/path/URL/query/results, dismiss the row.
- data: the tool-call part of the assistant-ui message stream (`lib/chat-messages/tool-parts.ts`); no separate API — the payload arrives inline with the message.
- ios note: The single most important thing to port faithfully. Build one `ToolRow` SwiftUI view driven by a `ToolView` struct mirroring `fallback-model/types.ts`, with a per-tool subtitle/detail switch.

### Tool run grouping
- desktop files: `components/assistant-ui/tool/fallback.tsx` (`ToolRun`, `ToolRunFrame`, `splitRunItems`, `toolGroupKey`), `components/assistant-ui/tool/tool-feed-chrome.test.tsx`
- purpose: Collapses consecutive same-kind tool calls into one run header with a count.
- shows: A run header ("3 searches") above the grouped rows; the individual rows are revealed when the run is expanded.
- actions: expand/collapse the whole run; open/collapse one row inside it.
- data: derived from the message part order.
- ios note: Same disclosure pattern as the single row — implement both with one view and a `children` slot.

### File edit / patch row (inline diff)
- desktop files: `components/assistant-ui/tool/fallback.tsx` (`buildToolView` → `inlineDiff`), `components/chat/diff-lines.tsx` (`parseDiff`, `DiffBody`, `SyntaxDiff`, `FileDiffPanel`, `DiffLine`), `components/chat/code-editor.tsx` (CodeMirror 6 editor), `lib/tool-render-class.ts` (`isFileEditTool`)
- purpose: Shows a file write/patch as an inline unified diff.
- shows: A syntax-highlighted diff with per-line `+`/`−` tinting, a `+added/−removed` stat in the header, the file path as the subtitle; the row auto-expands when a diff exists; a `write_file` with no diff is suppressed entirely (it's a duplicate of the patch row).
- actions: expand/collapse, copy the diff or the path, open the file in the preview.
- data: `inline_diff` / `diff` field of the tool result; file content via `@/api/sessions` media pipeline / `lib/media`.
- ios note: Diff rendering is a big lift — plan a dedicated `DiffView` (the iOS project already has `HermesIOS/Features/Preview/DiffView.swift`).

### Terminal / execute_code row
- desktop files: `components/assistant-ui/tool/fallback.tsx` (`TerminalTranscript`, `buildToolView` → `stdout`/`stderr`/`terminalCommand`/`terminalExitCode`), `components/chat/terminal-output.tsx`, `lib/summarize-command.ts`
- purpose: Shows a shell command the agent ran and its output.
- shows: A `$`-prefixed command transcript; **stdout and stderr as separate labelled streams** (stderr deliberately not painted red); the process exit code; a running elapsed timer while pending.
- actions: expand/collapse, copy the output or the command.
- data: `output` / `stdout` / `stderr` / `lines` / `exit_code` / `duration_s` fields of the tool result.
- ios note: Terminal output is long — cap it and offer "open full output". A real embedded PTY is not portable to iOS; the agent-side terminal tool row is fine.

### Web search row
- desktop files: `components/assistant-ui/tool/fallback-model/index.ts` (`extractSearchResults`, `collectResultItems`), `components/assistant-ui/tool/fallback.tsx` (`SearchResultsList`)
- purpose: A structured list of search hits rather than a text blob.
- shows: The query as the subtitle; up to 6 hits, each with a title, URL and snippet; a "N results" count label; a duration label.
- actions: expand, copy all results as text, open a hit in the preview.
- data: `web_search` tool result (`results` / `search_results` / `sources` / `organic_results` arrays).
- ios note: A simple `List` of link rows; tapping opens Safari or the in-app preview.

### Browser tool row (navigate / click / fill / snapshot / screenshot)
- desktop files: `components/assistant-ui/tool/fallback-model/index.ts` (`toolSubtitle` browser branches, `summarizeBrowserSnapshot`, `browserExecStepLabel`), `components/assistant-ui/tool/fallback.tsx`
- purpose: Rows for the in-app browser automation tool.
- shows: `browser_navigate` → the hostname; `browser_snapshot` → a summary ("12 buttons · 8 links · 3 inputs" + top control labels); `browser_click` → the clicked ref or label; `browser_fill`/`browser_type` → "Field: … · Value: …"; `browser_take_screenshot` → an image thumbnail via `imageUrl`.
- actions: expand/collapse; open the screenshot in the preview.
- data: the browser tool results in the message stream.
- ios note: The desktop drives a real embedded browser; on iOS you cannot. Keep the rows (they are just transcript data) but drop any live browser control.

### read_file row
- desktop files: `components/assistant-ui/tool/fallback-model/index.ts` (`readFileDisplayTarget`, `readFileLineLabel`)
- purpose: Shows a file read.
- shows: "Read src/foo.ts L10-L24" — the basename plus a line range derived from `offset`/`limit`; the content in the expanded body rendered as code.
- actions: expand/collapse, copy the content or the path.
- data: the `read_file` tool result (`content`).
- ios note: Cheap to port; the line-range label is the valuable part.

### Approval card (pending tool approvals)
- desktop files: `components/assistant-ui/tool/approval.tsx` (`ApprovalQueue`, `ApprovalCard`, `AccessApprovalCard`, `CommandApprovalCard`, `DenyReasonForm`, `ApprovalTargetLines`, `useApprovalResponder`), `components/assistant-ui/tool/approval-activity.tsx`
- purpose: The inline "the agent wants to do X — approve / deny" prompt, stacked when several are pending.
- shows: The tool name, the target (command lines or file paths), a **deny reason** text field (max 500 chars), and an "always allow" option when the request supports it; a card stack with a position indicator ("2 of 3").
- actions: approve once, approve always, deny with a reason, skip; cards can float (`ApprovalPlacementContext`: `inline` vs `floating`) or be dismissed.
- data: `approval.request` gateway events, answered with an approval response method; restore-on-resume via `app/session/hooks/use-session-actions/restore-pending-approval.ts`.
- ios note: **Highest priority for iOS.** A phone user must be able to approve or deny from a push notification, then see the result land in the transcript.

### Delegate / subagent tool row
- desktop files: `components/assistant-ui/tool/delegate.tsx` (`DelegateTool`, `DelegateRowView`), `components/assistant-ui/tool/delegate-model.ts`, `components/assistant-ui/tool/run-summary.ts`
- purpose: Shows a delegated sub-agent call and its sub-rows.
- shows: A nested list of delegated rows with their own status glyphs; nesting is capped at `TICKER_DEPTH = 6`.
- actions: expand/collapse; open the subagent transcript (see Subagent transcript below).
- data: the `delegate` tool result; subagent snapshots via `app/chat/composer/status-stack/use-subagent-snapshot.ts`.
- ios note: Render as an indented nested list; the iOS port should also offer a dedicated subagent screen.

### Clarify tool (agent asks the user a question)
- desktop files: `components/assistant-ui/clarify/index.tsx` (`ClarifyTool`), `clarify/pending.tsx` (`ClarifyToolPending`), `clarify/settled.tsx` (`ClarifyToolSettled`), `clarify/core/choice-row.tsx`, `clarify/core/question-block.tsx`, `clarify/core/confirm-bar.tsx`, `clarify/core/use-clarify-keys.ts`, `clarify/undelivered-notice.tsx`
- purpose: A structured question the agent asks the user mid-turn, with choice buttons and a free-text answer.
- shows: One question block per question, each with lettered choice buttons (A, B, C…), a free-text draft field, and a confirm bar; a keyboard-shortcut handler for the letters; an "undelivered" notice when the answer never reached the gateway.
- actions: pick a choice, type a custom answer, confirm, skip.
- data: `clarify` tool call; answered via `prompt.submit` with `answers` / `questions` (see `api/canonical-protocol.ts`).
- ios note: A modal sheet over the transcript with big tap targets. Like approvals, it must be actionable from a notification.

### Memory tool row
- desktop files: `components/assistant-ui/tool/fallback-model/index.ts` (memory branches), `components/assistant-ui/tool/fallback.tsx` (`memoryLegendary`)
- purpose: Shows a memory write/read.
- shows: On success, a distinct gold→purple chrome (`tool-memory-legendary-meta`) instead of the plain scaffold grey; only the human-readable `message`, never the raw payload; an "entry count" for successful batches; amber (not red) when the store refuses an over-limit batch.
- actions: expand/collapse.
- data: the `memory` tool result.
- ios note: The special chrome is a small detail; the message text is what matters.

### Cron job tool row
- desktop files: `components/assistant-ui/tool/fallback-model/index.ts` (`cronjobSubtitle`, `cronjobDetail`)
- purpose: Shows a scheduled-job operation the agent performed.
- shows: A subtitle ("3 cron jobs") and a detail block listing up to 20 jobs as "- name · schedule"; for a single job, Schedule / Repeat / Delivery / Next run rows.
- actions: expand/collapse.
- data: the `cronjob` tool result; jobs also come from `@/api/cron` (`getCronJobs`).
- ios note: A plain list; the Scheduled-jobs page is a separate surface.

### Terminal transcript / diff / code card (shared blocks)
- desktop files: `components/chat/code-card.tsx`, `components/chat/shiki-block.tsx`, `components/chat/shiki-highlighter.tsx`, `components/chat/syntax-diff.tsx`, `components/chat/log-tail.tsx` (`LogTail`), `components/chat/generated-image-result.tsx` (`GeneratedImage`), `components/chat/transcript-video.tsx` (`TranscriptVideo`), `components/chat/image-generation-placeholder.tsx`, `components/chat/zoomable-image.tsx` (`ZoomableImage`, `ImageLightbox`), `components/chat/preview-attachment.tsx`
- purpose: The rich content blocks an assistant message can embed.
- shows: Code cards with a copy button and language chip; shiki-highlighted code; a log tail with search; generated images with a placeholder while rendering; videos with remembered playback position; zoomable images with a lightbox (download + open).
- actions: copy code, expand a log tail, search inside a log, zoom an image, download it, open a video.
- data: inline in the message stream; images resolve through the authenticated media pipeline (`lib/media`, `lib/tool-media-renderers.ts`).
- ios note: iOS already has `HermesIOS/Features/Preview/DiffView.swift` and `MarkdownText.swift`; the image lightbox and video player are straightforward SwiftUI.

---

## Composer

### Composer (main bar)
- desktop files: `app/chat/composer/index.tsx` (`ChatBar`, `ChatBarFallback`), `app/chat/composer/types.ts` (`ChatBarState`), `app/chat/composer/rich-editor.tsx`, `app/chat/composer/focus.ts` (`ComposerTarget`, `onComposerModelMenuRequest`), `app/chat/composer/scope.tsx` (`ComposerScopeProvider`, `useComposerScope`), `app/chat/composer/floating-surface.tsx`, `app/chat/composer/contrib.ts`
- purpose: The message input surface at the bottom of every chat.
- shows: A contentEditable rich editor with inline reference chips; a **controls row**; a leading "+" button; the trailing send cluster; a pop-out chrome handle; the composer surface dims to 30% opacity when the transcript is scrolled up (hover restores it); a URL dialog; the composer can dock or float (pop out) as a separate draggable surface.
- actions: type, paste (text, images, large pastes), drag-and-drop files/folders onto it, screenshot the screen into the prompt (`use-composer-screenshot`), undo/redo (`use-composer-undo`), send (Enter or the send button), steer a running turn, queue a message, pop the composer out, drag the composer to a different pane.
- data: draft state in `store/composer.ts` + `app/chat/composer/hooks/use-composer-draft.ts`; send goes through `app/session/hooks/use-prompt-actions/submit.ts` → `prompt.submit`.
- ios note: This is the anchor screen. A `TextEditor` with an attachment row above and a controls row below; the rich chip editor can be approximated with `TextEditor` + a chip list, but `@`-mention insertion needs a custom `UITextView` wrapper.

### Attachment list
- desktop files: `app/chat/composer/attachments.tsx` (`AttachmentList`, `AttachmentPill`, `AttachmentThumb`), `store/composer.ts` (`ComposerAttachment`)
- purpose: The chips of files/images/URLs staged on the next message.
- shows: One rounded chip per attachment with a kind icon (`file`, `folder`, `image`, `terminal`, `url`), a thumbnail for images, an upload spinner overlay, a red error overlay on upload failure, the label, and a secondary detail line (usually the path); a small × to remove.
- actions: tap to preview the attachment (images open a lightbox; other kinds open the preview pane), remove the chip.
- data: `@/api/sessions` upload path via `app/chat/composer/hooks/use-composer-image-requests.ts` and `app/chat/composer/hooks/use-composer-drop.ts`; local file read via `lib/desktop-fs`.
- ios note: On iOS, "attach" must come from the photo library / Files app / camera. The chip-with-kind-icon and upload-state overlay patterns port directly.

### Attachment "+" context menu
- desktop files: `app/chat/composer/context-menu.tsx` (`ContextMenu`, `PromptSnippetsDialog`, `ContextMenuItem`)
- purpose: The plus button's menu — what to attach, and prompt snippets.
- shows: An "Attach" label with rows: **Files**, **Folder**, **Images**, **Paste image**, **URL**; a separator; **Prompt snippets**; then any plugin-registered attachment providers; a footer hint "Type @ to mention files".
- actions: open the native file picker, folder picker, image picker, paste a clipboard image, open the URL dialog, open the prompt-snippets dialog, run a contributed attachment provider.
- data: `useComposerAttachmentProviders()` (`app/chat/composer/contrib.ts`); native dialogs via `lib/desktop-fs` `selectDesktopPaths`.
- ios note: `UIDocumentPickerViewController` / `PHPickerViewController` replace the desktop dialogs; "paste image" becomes "paste from clipboard" or a Photos action.

### Prompt snippets dialog
- desktop files: `app/chat/composer/context-menu.tsx` (`PromptSnippetsDialog`, `SNIPPET_KEYS = ['codeReview', 'implementationPlan', 'explainThis']`)
- purpose: Pre-written prompts the user can insert into the composer.
- shows: A titled dialog listing three snippets with a label and description each.
- actions: tap a snippet to insert its text into the composer.
- data: i18n strings (`t.composer.snippets.*`).
- ios note: Three strings — trivial to port, decent value.

### Slash command palette
- desktop files: `app/chat/composer/hooks/use-slash-completions.ts` (`useSlashCompletions`), `app/chat/composer/trigger-popover.tsx` (`ComposerTriggerPopover`), `app/chat/composer/slash-refs.ts`, `lib/desktop-slash-commands.ts` (`DESKTOP_COMMAND_SPECS`, `isDesktopSlashCommand`, `isDesktopSlashSuggestion`, `isDesktopSlashExtensionCommand`, `rankSkillCommands`, `slashCompletionGroup`), `app/session/hooks/use-prompt-actions/slash.ts` (`runSlash`)
- purpose: The `/` completion popover and the dispatcher behind it.
- shows: A popover grouped under headers **Commands**, **Skills**, **Options**; each row shows the command name and a one-line description (the registry description, or the arg-specific meta for option rows); skill commands get an accent pill; the bare `/` list is pruned to the skills the user actually reaches for and never-used built-ins are hidden. Special arg stages: `/skin <theme>` lists desktop themes client-side; `/resume|/sessions|/switch <query>` lists recent sessions inline (up to 7) plus a "Browse all sessions" entry.
- actions: type `/`, filter, pick a command (it inserts a chip), pick an option (inserts the full token, e.g. `/personality alice`), press Enter to run the command directly, or use the "Browse all sessions" entry to open the session picker overlay.
- data: gateway `commands.catalog` and `complete.slash` RPCs (`app/chat/composer/hooks/completion-route.ts`), cached per session/profile in `lib/slash-completion-cache.ts`; the offline fallback registry is `lib/desktop-slash-registry.json`.
- ios note: Port the RPC calls and the three group headers. The whole palette is worth having — it is the only discoverable surface for skills.

### @ reference completion
- desktop files: `app/chat/composer/hooks/use-at-completions.ts` (`useAtCompletions`, `classify`, `REF_STARTERS = ['file','folder','url','image','tool','git']`), `app/chat/composer/inline-refs.ts`, `app/chat/composer/path-refs.ts`, `app/chat/composer/url-refs.ts`
- purpose: `@`-triggered mention of files, folders, URLs, images, tools and git refs.
- shows: A completion list of matching paths/labels; the starters themselves (`@file:`, `@folder:`, …) are offered when the query is empty.
- actions: pick a reference (it becomes an inline chip in the editor), or type the kind prefix manually.
- data: `complete.at`-style gateway RPC; path scanning relative to the session's cwd.
- ios note: Harder on a phone (no filesystem). On iOS, limit `@` to URLs and files already known from the session's file panel.

### Emoji completion
- desktop files: `app/chat/composer/hooks/use-emoji-completions.ts`
- purpose: `:shortcode:` emoji completion in the composer.
- shows: A small grid of matching emoji.
- actions: pick an emoji to insert.
- data: bundled emoji data.
- ios note: Use the iOS emoji keyboard instead — drop this.

### Model picker pill
- desktop files: `app/chat/composer/model-pill.tsx` (`ModelPill`), `app/model-picker-overlay.tsx`, `app/model-visibility-overlay.tsx`, `lib/model-status-label.ts` (`formatModelPillLabel`, `providerDisplayName`), `app/session/hooks/use-model-controls.ts`
- purpose: Shows and changes the session's model.
- shows: A pill with the model label (including fast-mode / service-tier suffixes), a provider name in the tooltip, a spinner while the model resolves, a **pin dot** when a manual pick is pinned for new chats; the dropdown reuses the live `model.options` menu (`modelMenuContent`), falling back to the full model-picker dialog when the gateway is closed.
- actions: pick a model from the dropdown; open the full picker; the pill is bound to the `composer.modelPicker` hotkey, routed to exactly one surface.
- data: `model.options` RPC; `@/api/models` (`getGlobalModelOptions`, `getGlobalModelInfo`, `setGlobalModel`, `getRecommendedDefaultModel`).
- ios note: The iOS project already has `HermesIOS/Features/Chat/ModelPickerSheet.swift` — this maps to it directly.

### Reasoning effort pill
- desktop files: `app/chat/composer/reasoning-pill.tsx` (`ReasoningPill`), `lib/reasoning-effort.ts` (`reasoningEffortClamp`, `reasoningEffortLabel`)
- purpose: Shows and sets the reasoning effort for the current model.
- shows: The effort label (e.g. "Effort: high"); a spinner until the session reports its own effort; the tooltip explains which wire value is sent.
- actions: pick an effort level.
- data: `session.info` / `session.model` (reasoning config); `api/canonical-protocol.ts` `canonical-reasoning-config-set`.
- ios note: Small dropdown; keep it next to the model pill.

### Project / working-directory picker
- desktop files: `app/chat/composer/workspace-controls.tsx` (`ComposerProjectPill`, `ComposerWorkspaceControls`)
- purpose: Picks the project (cwd) the session works in.
- shows: A pill with a folder icon and the project name (or path leaf); a dropdown listing the current full path, up to 8 known projects (with a check on the active one), "Change folder…", "New project", and — when a project is active — "Rename project" and "Add folder to project"; then "Copy path" and "Reveal in sidebar".
- actions: switch project, browse for a folder, create/rename a project, add a folder to the project, copy the path, reveal the path in the files tree.
- data: `store/projects.ts` (`$projectTree`, `refreshProjectTree`, `openProjectCreate`, `openProjectRename`, `openProjectAddFolder`, `setActiveProject`); `session.cwd.set` RPC.
- ios note: The phone has no filesystem of its own — the project picker becomes "pick a folder on the connected machine". Name it that way in the UI.

### Approval mode picker
- desktop files: `app/chat/composer/workspace-controls.tsx` (`ComposerApprovalPill`), `store/approval-mode.ts` (`$approvalModes`, `setApprovalModeForProfile`)
- purpose: Chooses how tool approvals are handled for the active profile.
- shows: A pill labelled Manual / Smart / Off (a filled zap glyph when Off); a radio list of the three modes, each with a description.
- actions: set the mode (per profile).
- data: `setApprovalModeForProfile` → gateway RPC; `store/approval-mode.ts`.
- ios note: This is the setting that decides whether a phone user gets approval push notifications. Make it prominent on iOS.

### Voice menu (dictation, spoken replies, wake word, voice conversation)
- desktop files: `app/chat/composer/voice-menu.tsx` (`VoiceMenu`), `app/chat/composer/voice-fan.tsx` (`VoiceFan`), `app/chat/composer/voice-engine-rows.tsx` (`VoiceEngineRows`), `app/chat/composer/start-voice-button.tsx`, `app/chat/composer/hooks/use-voice-conversation.ts`, `use-voice-recorder.ts`, `use-mic-recorder.ts`, `use-voice-live-conversation.ts`
- purpose: Every voice control behind one trigger.
- shows: A single trigger whose glyph **reports the loudest live voice state** (mic → square when recording → spinner when transcribing → ear when the wake word listens); the menu contains "Start voice", a voice-engine row group, a checkbox "Voice dictation" / "Stop dictation", a checkbox "Speak replies" / "Stop speaking replies", and a wake-word checkbox ("hey hermes") with its current state and any backend notice.
- actions: start a full voice conversation, dictate a message, toggle spoken replies, toggle the wake word, pick the voice engine.
- data: gateway voice/STT/TTS methods; `store/wake-word.ts` (`$wakeWord`, `toggleWakeWord`).
- ios note: iOS has excellent voice APIs (SFSpeechRecognizer, AVSpeechSynthesizer) and can do wake-word via `SpeechAnalyzer`/`AudioEngine`. The dictation + speak-replies toggles are the easy wins; the live conversation is harder.

### Voice conversation pill (active conversation state)
- desktop files: `app/chat/composer/controls.tsx` (`ConversationPill`, `ConversationIndicator`), `app/chat/composer/voice-activity.tsx`
- purpose: The controls shown while a hands-free voice conversation is running.
- shows: A wake-word ear (paused while the conversation holds the mic), a mic/mic-off toggle, a "Stop" pill, and an "End" pill with a live 5-bar audio level meter (or a spinner while the model speaks); an `sr-only` status region announcing Speaking / Transcribing / Thinking / Muted / Listening.
- actions: mute/unmute, stop listening, end the conversation.
- data: `use-voice-conversation` (`ConversationStatus`), audio level store.
- ios note: A compact bottom bar above the keyboard; the level meter is a nice touch and trivial with AVAudioRecorder metering.

### Wake word toggle (standalone)
- desktop files: `app/chat/composer/controls.tsx` (`WakeWordButton`), `store/wake-word.ts`
- purpose: The always-visible ear that turns passive "hey hermes" listening on/off.
- shows: An ear (listening, accent-highlighted) or ear-off; the tooltip carries the backend's refusal reason (missing STT/TTS, deps installing, no mic permission).
- actions: toggle the wake word.
- data: `store/wake-word.ts` → gateway wake-word method.
- ios note: The always-visible affordance matters more on iOS than the desktop row it lives in.

### Queue panel (queued messages)
- desktop files: `app/chat/composer/queue-panel.tsx` (`QueuePanel`), `app/chat/composer/queue-slot.tsx`, `app/chat/composer/queue-scope.tsx`, `store/composer-queue.ts` (`QueuedPromptEntry`, `isSteerableEntry`)
- purpose: The FIFO of messages waiting behind a running turn.
- shows: A status section labelled "Queued (N)" — or "Queued — paused (N)" after an explicit Stop/Esc or a lost turn; each row shows the message preview (2 lines, expandable past 140 chars or multiline), an attachment count, an "Editing in composer" note, and a "lost turn" note with a **Discard** button; row actions are Edit, Steer (only where the host serves it), and Send now / Send next.
- actions: edit a queued message (it moves into the composer), send one now, steer one into the live turn, delete one, resume a parked queue, discard a lost turn.
- data: `store/composer-queue.ts`; the server-side variant carries `serverStatus` and `serverControls` (`replace`, `steer`) and does not offer send-next (reordering would break the owner's FIFO).
- ios note: A bottom sheet titled "Queued" above the composer. The "paused / lost turn" state is the tricky bit — make the Discard button prominent.

### Status drawer / composer status stack
- desktop files: `app/chat/composer/status-stack/index.tsx` (`ComposerStatusStack`), `status-stack/drawer.tsx` (`SessionStatusDrawer`, `StatusDrawerToggle`, `StatusDrawerContent`), `status-stack/status-row.tsx` (`StatusItemRow`), `status-stack/subagent-section.tsx`, `status-stack/subagent-controls.tsx`, `status-stack/subagent-transcript.tsx`, `status-stack/coding-row.tsx` (`CodingStatusRow`), `status-stack/preview-row.tsx` (`PreviewStatusRow`), `status-stack/session-control.tsx` (`SessionControlSections`), `status-stack/session-control-goal.tsx`, `session-control-heartbeat.tsx`, `session-control-loop.tsx`
- purpose: The live strip above the composer showing what the session is doing right now.
- shows: A collapsible drawer with sections for **todos/coding status**, **subagents** (with their controls and transcript), **session controls** (goal, heartbeat, loop), **preview items**, and the queue; each item is a status row with a leading icon, a trailing action set, and an optional dismiss; a toggle chevron in the composer collapses the whole stack.
- actions: expand/collapse the drawer, open a subagent transcript, control a subagent (send it text), start/stop a heartbeat or loop, dismiss an item.
- data: gateway `process.list` / status events; `app/chat/composer/status-stack/use-background-process-sync.ts`, `use-subagent-snapshot.ts`; `app/session/hooks/use-session-actions/session-usage.ts`.
- ios note: This is the "what is Hermes doing right now" panel. On a phone it deserves a dedicated screen, not a drawer — it is the main way to watch a long turn.

### Micro-action badges (above the composer)
- desktop files: `app/chat/composer/micro-actions.tsx` (`ActionBadges`), `app/chat/composer/hooks/use-micro-actions.ts`
- purpose: Contributed pill buttons contributed for the current session, shown on the strip above the composer.
- shows: A row of small pill buttons contributed by plugins/core.
- actions: press a pill to run its action.
- data: `store/` contribution registry (`COMPOSER_AREAS.actions`).
- ios note: Low priority — keep the seam, not the content.

### Send-target hint / prepared-image recovery / restored-draft notice
- desktop files: `app/chat/composer/send-target-hint.tsx` (`SendTargetHint`), `app/chat/composer/prepared-image-recovery.tsx` (`PreparedImageRecovery`), `app/chat/composer/restored-draft-notice.tsx` (`RestoredDraftNotice`), `app/chat/composer/discard-lost-prompt.tsx`
- purpose: Small banners above the composer that explain where the next message will go, and recover drafts/images lost to a failed submit.
- shows: A "sending to X" hint; a banner offering to restore a prepared image after a failed submit; a "draft restored" notice with an Undo; a "prompt lost" discard affordance.
- actions: restore, undo, discard.
- data: `app/chat/composer/hooks/use-composer-submit.ts`, `app/chat/composer/hooks/use-card-waiting-submit.ts`.
- ios note: Port the "restore your lost prompt" banner — it is the difference between a lost draft and a lost message on a flaky phone connection.

### URL dialog
- desktop files: `app/chat/composer/url-dialog.tsx` (`UrlDialog`), `app/chat/composer/hooks/use-composer-url-dialog.ts`
- purpose: A small modal for adding a URL to the next message.
- shows: A single text field with the URL and a submit button.
- actions: type/confirm a URL; cancel.
- data: `onAddUrl` prop; a URL becomes a composer attachment.
- ios note: A simple `TextField` sheet.

---

## Sessions / agents sidebar

### Global nav rail (top of the sidebar)
- desktop files: `app/chat/sidebar/simplified-global-nav.tsx` (`SimplifiedGlobalNav`, `RailButton`, `RailSplitMenu`), `app/chat/sidebar/nav-items.tsx` (`SIDEBAR_NAV`, `useSidebarNavItems`), `app/chat/sidebar/inbox-nav-badge.tsx`
- purpose: The icon rail with the app's top-level destinations and the New Session button.
- shows: Rows: **New session** (robot glyph), **Capabilities**, **Messaging**, **Inbox** (with an unread badge), **Artifacts** (advanced tier), **Scheduled jobs** (advanced tier); plus any plugin-contributed rows via the `sidebar.nav` registry area. The rail collapses to icons and re-expands on hover.
- actions: start a new session, navigate to a route, open a row's split/settings variant.
- data: `app/routes.ts` (`APP_ROUTES`), `store/sidebar-nav.ts`, `store/inbox.ts`.
- ios note: On iOS this becomes a tab bar or a top-nav row. Only New session + Inbox matter for the chat surface.

### Sessions list
- desktop files: `app/chat/sidebar/simplified-session-list.tsx` (`SimplifiedSessionList`, `SessionRow`, `SessionFoldBar`), `app/chat/sidebar/sessions-section.tsx` (`SidebarSessionsSection`), `app/chat/sidebar/virtual-session-list.tsx`, `app/chat/sidebar/load-more-row.tsx`, `app/chat/sidebar/order.ts`
- purpose: The list of sessions for the active profile/connection.
- shows: One row per session with a **status dot** (`session-status-dot.tsx`: idle / busy / error / attention), the session title, a last-message preview, the model name, an age label ("2h", "Yesterday"), a todo-progress counter, a pin marker, and an unread marker; rows are bucketed under date dividers; a fold bar collapses the list; the list is virtualized past `VIRTUALIZE_THRESHOLD = 25` rows and has a "load more" row.
- actions: open a session, drag to reorder, drag a session onto a chat pane to split/stack it, pin, select.
- data: `@/api/sessions` — `listSidebarSessions`, `listSessions`, `listAllProfileSessions`; `store/session.ts` (`$sessions`); search via `searchSessions`.
- ios note: A `List` with `.searchable`; the status dot and the age label are the two things that must survive. Drag-to-split has no phone equivalent — drop it.

### Session row actions (kebab)
- desktop files: `app/chat/sidebar/session-actions-menu.tsx` (`SessionActionsMenu`), `app/chat/sidebar/session-row-actions.tsx`, `app/chat/sidebar/split-submenu.tsx`
- purpose: The per-session menu.
- shows: Items including **Open in new tab**, **New window**, **Rename** (inline editable), **Pin / Unpin**, **Branch from here**, **Export**, **Archive / Unarchive**, **Delete**, **Copy ID**, **Move to project** (and remove from project), plus a split-view submenu.
- actions: all of the above.
- data: `@/api/sessions` — `renameSession`, `deleteSession`, `setSessionArchived`, `setSessionPinnedRemote`, `setSessionUnreadRemote`, `setSessionProjectMembershipRemote`; branch via `session.branch`.
- ios note: A swipe-action row plus a context menu: Rename, Pin, Archive, Delete, Share/Export.

### Gateway / profile groups (multi-backend sidebar)
- desktop files: `app/chat/sidebar/gateway-groups.tsx` (`GatewayProfileGroups`, `GatewayProfileGroup`, `ProfileGroupHeaderSlot`), `app/chat/sidebar/gateway-group-model.ts`, `app/chat/sidebar/connection-switcher.tsx` (`ConnectionSwitcher`, `ConnectionLabel`), `app/chat/sidebar/local-device-switcher.tsx`, `app/chat/sidebar/fleet-rail.tsx`
- purpose: Groups sessions by the backend (local / SSH / URL+token / Cloud) and profile, with a switcher per group.
- shows: A group header with the connection glyph, the profile name, and a switcher; the group can be collapsed; each group header carries a contributed header slot (used by the Bots plugin).
- actions: switch connection, switch profile, collapse a group, connect to a new backend.
- data: `store/connections.ts` (`$connectionsRegistry`), `store/profile.ts` (`$activeGatewayProfile`, `$profiles`), `@/api/profiles` (`getProfiles`).
- ios note: This is where the phone earns its keep — a phone is almost always talking to a remote gateway. The connection list becomes a prominent switcher.

### Agents list
- desktop files: `app/chat/sidebar/simplified-agent-list.tsx` (`SimplifiedAgentList`, `NewAgentFallback`), `app/chat/sidebar/use-simplified-agents.ts`, `app/chat/sidebar/use-agent-sidebar.ts`, `app/chat/sidebar/use-agent-sidebar-attention.ts`
- purpose: Lists the Hermes profiles as "agents" you can start a chat with.
- shows: An agent row per profile with an avatar, name and attention indicator; a "new agent" affordance that lazy-loads `app/agent-settings/new-agent-dialog.tsx`.
- actions: open an agent's chat, create a new agent.
- data: `@/api/profiles` (`getProfiles`, `createProfile`); `store/profile.ts`.
- ios note: Merge with the profile switcher — on a phone, "agents" and "profiles" are the same list.

### Sidebar filter menu
- desktop files: `app/chat/sidebar/filter-menu.tsx` (`SidebarFilterMenu`), `app/chat/sidebar/simplified-agent-list`/`use-simplified-session-search.ts`, `app/chat/sidebar/session-index.ts`
- purpose: Narrows the session list by type/state.
- shows: A menu of checkbox and radio options (unread / pinned / archived / by agent / by project / by connection), each with a glyph.
- actions: toggle filters; the list re-filters live.
- data: `store/session-index.ts`, `use-simplified-session-search.ts`, `use-server-session-search.ts`.
- ios note: On iOS, replace the menu with the search field plus a filter chip row.

### New session picker (profile picker)
- desktop files: `app/chat/sidebar/simplified-new-session.tsx` (`SimplifiedNewSession`, `AgentTag`), `app/chat/sidebar/simplified-new-session-model.ts`, `app/chat/sidebar/profile-launch-menu.tsx`, `app/chat/sidebar/profile-dropdown-switcher.tsx`
- purpose: Chooses which agent/profile a new session starts in.
- shows: A button labelled "New session in …" with an agent tag; a Select dropdown of profiles.
- actions: pick a profile, start a new session.
- data: `store/profile.ts`, `@/api/profiles`.
- ios note: A single "New chat" button plus a profile picker in the nav.

### Project dialog (create/rename a project)
- desktop files: `app/chat/sidebar/project-dialog.tsx`, `app/chat/sidebar/projects/` (`base-branch-picker.tsx`, `gateway-project-rows.tsx`, `entered-content.tsx`), `store/projects.ts`
- purpose: Creates, renames, and adds folders to a project.
- shows: A dialog with a name field, a folder picker, a base-branch picker, and the list of folders already in the project.
- actions: create, rename, add a folder, remove a folder, pick a base branch.
- data: `store/projects.ts` (`openProjectCreate`, `openProjectRename`, `openProjectAddFolder`, `refreshProjectTree`).
- ios note: Low priority on iOS; the project concept is remote-machine-side.

### Session tile (split chat pane)
- desktop files: `app/chat/session-tile.tsx` (`SessionTilePane`, `TileChat`, `SessionTabMenu`, `SessionTileCloseConfirm`, `stackSessionTilesIntoMain`), `app/chat/route-tile.tsx`, `app/chat/pane-mirror.ts`
- purpose: A second chat open beside the first in a split pane, with its own tab in the pane's tab strip.
- shows: A full chat surface (its own transcript + composer) inside a tab; the tab lead glyph, a close confirm when the session is busy, and a tab menu.
- actions: open, close, stack into main, switch tabs.
- data: `store/session-states.ts` (`$sessionStates`, `sessionTileDelegate`), `app/chat/runtime-repository.ts`.
- ios note: iOS has no split panes. The tile becomes a second tab in a chat tab bar, or a pushed screen.

---

## Preview / right rail

### Preview pane (file / artifact / URL body)
- desktop files: `app/chat/right-rail/preview.tsx` (`PreviewTilePane`), `app/chat/right-rail/preview-pane.tsx` (`PreviewPane`, `PreviewLoadError`, `PreviewDocumentBody`), `app/chat/right-rail/preview-file.tsx` (`LocalFilePreview`, `MarkdownPreview`, `SourceView`, `PreviewModeSwitcher`, `EditControls`, `PreviewEmptyState`), `app/chat/right-rail/preview-artifact.tsx` (`ArtifactPreview`, `ArtifactLiveView`, `VersionStepper`)
- purpose: The body of the preview tab — shows a local file, an artifact, or a served URL.
- shows: For a file: a **mode switcher** (Rendered / Source / Edit), a markdown preview with styled code/tables/images/links, or a syntax-highlighted source view, or a CodeMirror editor with edit controls and a JSON formatter; for an artifact: the rendered artifact plus a **version stepper**; for a URL: an iframe or a sandboxed webview. Load failures show a titled error with a retry.
- actions: switch render/source/edit mode, edit and save a file, open the file in the OS, copy the path, download.
- data: `store/preview.ts` (`$previewTabs`, `openPreview`, `$previewReloadRequest`), `lib/local-preview.ts` (`normalizeOrLocalPreviewTarget`), the media pipeline (`lib/media`), `@/api/sessions` for file reads.
- ios note: The iOS project already has `HermesIOS/Features/Preview/PreviewPane.swift` and `WebPreviewView.swift`. Render/source switch is worth keeping; CodeMirror editing is not.

### Preview browser bar
- desktop files: `app/chat/right-rail/preview-browser-bar.tsx` (`PreviewBrowserToolbar`, `PreviewBrowserBar`, `BrowserHistoryControls`, `BrowserMoreMenu`, `normalizePreviewAddress`), `app/chat/right-rail/preview-browser-frame.ts`
- purpose: The address bar and browser controls for a URL preview.
- shows: Back / forward / reload buttons, an address field, a vault (saved login) button, an external-open button, a DevTools/console toggle, and a "more" menu.
- actions: navigate, go back/forward, reload, open externally, open the console.
- data: `store/preview.ts`; `app/chat/right-rail/preview-drive.ts` / `preview-drive-channels.ts` for the guest webview channel.
- ios note: iOS can only use `WKWebView` with a restricted bridge; keep back/reload/external-open, drop DevTools.

### Preview console
- desktop files: `app/chat/right-rail/preview-console.tsx` (`PreviewConsolePanel`, `ConsoleRow`, `formatConsoleEntries`, `clampConsoleHeight`), `app/chat/right-rail/preview-console-state.ts`, `preview-console-store.ts`
- purpose: The dev-console panel under a URL preview.
- shows: A scrollable list of console entries (level, timestamp, message); a send-to-console input; a copy action; a resizable height clamped to the viewport.
- actions: clear, copy an entry, send text to the page.
- data: the preview guest's console channel.
- ios note: Drop it on iOS — `WKWebView` gives no console access without a lot of work.

### Preview vault picker (saved logins)
- desktop files: `app/chat/right-rail/preview-vault-picker.tsx` (`PreviewVaultButton`, `loginsForOrigin`, `pageOrigin`, `resolveTabVaultOwner`), `app/chat/right-rail/preview-vault.ts`
- purpose: Fills a login from the credential vault into a URL preview.
- shows: A button that opens a picker of vault logins matching the page's origin.
- actions: pick a login and inject it into the page's fields.
- data: the vault store; owner-scoped per tab (`vaultOwnerKey`).
- ios note: Credential injection into a `WKWebView` on iOS is a big security decision. Out of scope for a first port.

### Preview tabs
- desktop files: `app/chat/right-rail/preview-tile.tsx` (`watchPreviewTiles`, `BrowserTabLabel`, `PreviewTabLead`), `app/chat/right-rail/preview-active-tab.ts`, `app/chat/right-rail/preview-popout-bridge.ts`
- purpose: The tab strip for previews (files, artifacts, URLs, browser tabs).
- shows: A tab per open preview with an icon and title; tabs can be dragged, split, stacked and closed; a browser tab shows its page title.
- actions: open/close/split/pop-out a preview tab.
- data: `store/preview.ts` (`$previewTabs`).
- ios note: Preview tabs become a horizontal scroll of tabs above the preview, or a sheet stack.

### Preview annotate (annotate the preview)
- desktop files: `app/chat/right-rail/preview-annotate-host.ts`, `preview-annotate-card.tsx`, `app/chat/right-rail/preview-act.ts` (`preview-act.ts` — the annotate/drive action surface), `lib/preview-annotate/`, `lib/preview-act/`
- purpose: Lets the user hand a selected region of the preview back to the agent as a note.
- shows: An annotate pill in the preview toolbar; a card describing the captured region.
- actions: capture a region, send it to the chat.
- data: the `annotate_preview` / `drive_preview` tool surface.
- ios note: Region capture needs a screenshot of the `WKWebView` — doable but later-stage.

---

## Right sidebar panels

### Files pane (project tree)
- desktop files: `app/right-sidebar/index.tsx` (`RightSidebarPane`, `FilesystemTab`, `FileTreeBody`, `PaneEmptyState`, `EmptyState`), `app/right-sidebar/files/tree.tsx` (`ProjectTree`), `app/right-sidebar/files/use-project-tree.ts`, `app/right-sidebar/files/prefs.ts`, `app/right-sidebar/files/ipc.ts`, `app/right-sidebar/files/dnd-manager.ts`, `app/right-sidebar/files/remote-picker.tsx`
- purpose: A browsable tree of the project's files, rooted at the session's cwd.
- shows: A header with the folder name, the full path (middle-ellipsised), and actions: **Show/hide ignored files** (eye toggle), **Refresh tree**, **Collapse all**; a lazy-loading tree of folders and files; empty states: "No project open" (with an "Open folder" button), "No files", "Unreadable"; a tree skeleton while loading.
- actions: expand/collapse folders, click a file to preview it, drag a file onto the composer to attach it, reveal a path, refresh.
- data: `use-project-tree.ts` → the gateway's file-tree/list RPC; `store/coding-status.ts` (`registerRepoStatusCwd`, `refreshRepoStatus`).
- ios note: The tree is remote-machine state — on iOS it is a read-only browser with a "send to chat" action. The drag-to-attach gesture becomes a long-press "Attach".

### Review pane (diff review)
- desktop files: `app/right-sidebar/review/index.tsx` (`ReviewPane`), `review/file-tree.tsx` (`ReviewFileTree`), `review/tree-data.ts`, `review/scope-row.tsx` (`ReviewScopeRow`), `review/churn-bar.tsx`, `review/ship-bar.tsx` (`ReviewShipBar`)
- purpose: Review the working-tree changes the agent made.
- shows: A header with a tree/list toggle, **Stage all**, **Revert all**, **Refresh**, **Close**; a **scope row** (uncommitted / branch / last-turn); a tree of changed files; and, for the selected file, a shiki-highlighted diff panel with the path, an added/removed count, and a Stage/Unstage toggle; the classic layout caps the diff at 55% height, the redesign gives it the larger share.
- actions: select a file, stage/unstage it, stage all, revert one file or all, switch scope, switch tree/list view, refresh, close the pane.
- data: `store/review.ts` (`$reviewFiles`, `$reviewDiff`, `$reviewScope`, `$reviewTreeMode`, `stageReviewFile`, `unstageReviewFile`, `requestRevert`, `confirmRevert`, `refreshReview`).
- ios note: Reading a diff on a phone is fine; **staging and reverting are destructive and should require confirmation** (the desktop already uses a `ConfirmDialog`).

### Ship bar (review pane footer)
- desktop files: `app/right-sidebar/review/ship-bar.tsx` (`ReviewShipBar`)
- purpose: The commit/ship footer of the review pane.
- shows: A summary of the staged change (files, +/- counts) and the commit action.
- actions: commit the staged change.
- data: `store/review.ts` / a gateway commit method.
- ios note: Committing from a phone is a reasonable "approve and ship" action — but it must be explicit and confirmed.

### Terminal rail (terminal tab strip)
- desktop files: `app/right-sidebar/terminal/rail.tsx` (`TerminalRail`, `TerminalRailItem`, `TerminalHostBadge`), `app/right-sidebar/terminal/rail-new-terminal.tsx` (`NewTerminalButton`), `app/right-sidebar/terminal/terminals.ts` (`$terminals`, `$activeTerminalId`, `selectTerminal`, `closeTerminal`, `closeOtherTerminals`, `closeAllTerminals`), `app/right-sidebar/terminal/reveal-focus.ts`
- purpose: The strip of open terminals (local shells and agent-attached terminals).
- shows: One square per terminal, marked active with an edge bar (vertical) or a fill (redesigned); an agent terminal shows an agent glyph in the accent colour; a **host badge** on each tab showing which connection it runs on (or a disconnect glyph when the gateway was removed); a "+" new-terminal button; a hide chevron; a context menu with Close / Close others / Close all / Hide.
- actions: select a terminal, close it, close others, close all, create a new one, hide the pane.
- data: `app/right-sidebar/terminal/terminals.ts`; `terminal-gateway.ts`; `store/connections.ts` for the host badge.
- ios note: An iOS app cannot host a PTY, but it *can* show the agent's terminal output read-only. Keep the rail as a list of the agent's running commands.

### Terminal pane (the terminal body)
- desktop files: `app/right-sidebar/terminal/persistent.tsx` (`PersistentTerminal`, `TerminalSlot`), `app/right-sidebar/terminal/instance.tsx` (`TerminalInstance`, `AgentTerminalInstance`), `app/right-sidebar/terminal/chrome.tsx` (`TerminalPaneChrome`), `agent-terminal-stream.ts`, `buffer.ts`, `snapshot-persister.ts`, `revive-snapshot.ts`, `clipboard.ts`, `selection.ts`, `links.ts`, `cwd-tracking.ts`, `terminal-context-menu.tsx`, `terminal-drop.ts`
- purpose: The actual terminal surface.
- shows: A live PTY with the working-directory badge, a persistent instance that survives hiding ("visibility is not lifecycle"), an agent-terminal variant that streams chunks from the gateway, a context menu (copy, paste, select all, clear), drag-and-drop of files onto the terminal, clickable links in the output, and a snapshot that can be revived when the terminal dies.
- actions: type and run commands, copy/paste, select, clear, resize, close.
- data: `terminal-gateway.ts` (the PTY channel over the gateway); `agent-terminal-stream.ts` (`registerAgentTerminalWriter`, `writeAgentTerminalChunk`, `syncAgentTerminalSnapshot`).
- ios note: Read-only on iOS: show the output and a copy button. Typing into a remote shell from a phone is possible but a bad first cut.

### File actions menu
- desktop files: `app/right-sidebar/file-actions.tsx`
- purpose: The shared per-file context menu in the file tree.
- shows: Copy path, reveal in sidebar, and other file verbs.
- actions: copy the path, reveal, and related file actions.
- data: `store/file-actions.ts` (`copyFilePath`), `store/layout.ts` (`revealFileInTree`).
- ios note: Copy path is the single most useful phone action on a file row.

---

## Chat items pane (the "items" side panel)

### Chat items pane
- desktop files: `app/chat/items/chat-items-pane.tsx` (`ChatItemsPane`, `ItemSections`, `ItemRow`, `ArtifactRow`, `FileRow`, `LinkRow`, `RoutineRow`), `app/chat/items/use-chat-items.ts`, `app/chat/items/chat-items-copy.ts`, `app/chat/items/chat-items-button.tsx`, `app/chat/items/chat-items-pane-id.ts`
- purpose: Everything the focused chat has produced or referenced, in one panel.
- shows: Developer mode tabs — **All / Routines / Artifacts / Files / Web** — each with a count; simple mode shows one "All items" list. Sections: Routines (the agent's cron jobs, with schedule and an attention dot), Artifacts (code / html / svg with kind, version count and time), Files (image thumbnail or file icon, type tag, time), Web (link title, host, time). Each section shows 3 rows then a "See all" link.
- actions: open an artifact (it opens inside the pane with a back button), open a file in the preview, open a link externally, jump to a routine on the Scheduled-jobs page.
- data: `app/artifacts/artifact-utils.ts` (`loadArtifactsForSessions`, `collectArtifactsForSession`), `app/artifacts/item-index-snapshot.ts` (`IndexedChat`), `@/api/cron` (`getCronJobs`), `store/artifacts.ts`, `store/chat-items.ts`.
- ios note: This is a genuinely mobile-first panel. On a phone it deserves to be a "Chat details" screen with the four sections stacked.

---

## Artifacts / Library

### Artifacts page (classic)
- desktop files: `app/artifacts/index.tsx` (`ArtifactsView`, `ClassicArtifactsView`), `app/artifacts/artifact-utils.ts` (`ArtifactRecord`, `ARTIFACT_FILTERS`, `loadArtifactsForSessions`, `collectArtifactsForSession`, `openArtifactRecord`, `paginationItems`, `artifactImageSrc`), `app/artifacts/item-index-snapshot.ts`
- purpose: The app-wide browser of every image, file and link produced across recent sessions.
- shows: A kind filter (`all` / `image` / `file` / `link`) driven by the `?tab=` route param; a search box; a paginated table with columns **Location** (session + cwd), **Primary** (the artifact itself — a thumbnail for images, a name for files, a link for URLs), and **Session** (title + time); pagination controls with page numbers and ellipses; a warning toast when some sessions could not be indexed ("Skipped N of M recent sessions while indexing artifacts").
- actions: filter, search, page, open an artifact (open the file / follow the link), jump to the source session.
- data: `listAllProfileSessions(30, 1)` + `getSessionMessages` (with `includeCompacted`, `order: 'oldest'`) via `@/api/sessions`; the index is rebuilt client-side by parsing markdown, tool payloads and media refs.
- ios note: The artifact index is expensive to compute on-device. The iOS port should fetch from a server-side index or cap the number of sessions scanned.

### Library page (redesign)
- desktop files: `app/library/library-page.tsx` (`LibraryPage`, `LibraryBody`, `LibraryState`, `SectionHead`), `app/library/library-collections.tsx` (`ItemThumb`, `itemTypeTag`, `formatItemTime`), `app/library/use-item-index.ts`, `app/library/library-image-view.tsx`, `app/library/library-markdown-view.tsx`, `app/library/library-actions.ts`, `app/library/library-copy.ts`
- purpose: The redesign's Artifacts page — the same data, organised as collections.
- shows: Section heads with counts and "View all"; image and markdown views for artifacts; skeleton loading and no-match/error states.
- actions: open an artifact, view all in a section.
- data: `app/library/use-item-index.ts` over the same artifact index.
- ios note: Pick ONE of the two layouts for iOS; the collections layout is closer to a phone gallery.

---

## Session import

### Session import view
- desktop files: `app/session-import/index.tsx` (`SessionImportView`), `app/session-import/api.ts` (`foreignRequest`, `ForeignPage`, `ForeignPreview`, `ForeignImportResult`), `app/session-import/session-import.css`
- purpose: Imports conversations from Claude Code and Codex into Hermes.
- shows: A header ("Import sessions") with the source computer and the destination profile; a left list with a segmented control (**All / Claude Code / Codex**), a search field, and rows grouped by date showing the source label, the turn count, the title and the cwd/excerpt, plus a "skipped N unreadable" note and a "More" button for pagination; a right preview pane rendering the selected conversation's messages as markdown, with a footer button that reads **Import** / **Open** (if already imported) / **Importing…**, and a notice explaining the copy behaviour.
- actions: filter by source, search, select a conversation, preview it, import it and jump to the imported session.
- data: `foreignRequest` → the gateway's foreign-session API (`list` / `preview` / `import`), scoped by `[connectionId, profile]`.
- ios note: Nice-to-have; the list+preview pattern is straightforward, but the source computer must be reachable from the gateway.

---

## Session picker / switcher

### Session picker dialog
- desktop files: `components/session-picker.tsx` (`SessionPickerDialog`), `app/session-picker-overlay.tsx` (`SessionPickerOverlay`), `app/chat/composer/composer-utils.ts` (`'session-picker': () => setSessionPickerOpen(true)`), `app/session/hooks/use-prompt-actions/slash.ts` (line ~1445), `store/session.ts` (`$sessionPickerOpen`, `setSessionPickerOpen`)
- purpose: The desktop's `/resume`, `/sessions`, `/switch` equivalent — a type-to-filter list of recent sessions.
- shows: A cmdk-style dialog with a search input ("Search…"), a **Sessions** group heading, one item per session showing a message glyph, the session title and its last-message preview, and a check mark on the currently open session.
- actions: type to filter, pick a session to resume it (via `openSessionFromPicker`), close the dialog.
- data: `listAllProfileSessions(200, 1, 'exclude')` from `@/api/sessions`.
- ios note: On iOS this is a full-screen sheet with a search bar — the single most-used navigation affordance after the composer.

### Session switch indicator
- desktop files: `app/chat/chat-switch-indicator.tsx` (`ChatSwitchIndicator`), `app/chat/route-session-state.ts`
- purpose: The overlay shown while a session switch is in progress.
- shows: States `idle` / `pending` / `slow` (>2s) / `stalled` (>10s) / `syncing` / `failed`, tinted by the target session's colour.
- actions: none (it reports progress); a failed state offers a retry via the resume overlay.
- data: `app/chat/route-session-state.ts`, `app/session/hooks/use-route-resume.ts`.
- ios note: On a phone the equivalent is a pull-to-refresh + a spinner in the nav bar. Keep the "failed" copy honest.

---

## Cross-cutting notes for the iOS port

- **Transport**: everything above rides the gateway JSON-RPC in `api/client.ts` (`hermesApi` / `hermesApiAs`) with `api/canonical-protocol.ts` normalising desktop calls onto the canonical wire (`session.mutate`, `session.resume`, `prompt.submit`). The iOS `HermesClient.swift` + `SSEParser.swift` already exist; extend them with `commands.catalog`, `complete.slash`, `model.options`, `approval.*` and `process.list`.
- **Streaming**: the transcript's live tail comes from gateway events (`app/session/hooks/use-message-stream/gateway-event/`), not polling. Keep that — a phone on a cellular link needs push/stream, not polling.
- **Approval and clarify are the two blocking interactions.** Both must be answerable from outside the app (push notification + deep link) or a phone user will be unable to use Hermes at all.
- **The composer is the product.** Attachments, slash commands, the model pill, the voice menu, and the queue are all one screen on desktop and must remain one screen on iOS.
- **Desktop-only affordances to drop**: split panes / session tiles, drag-to-split, embedded PTY typing, the browser DevTools console, the CodeMirror file editor, the preview vault injection, the full terminal rail's host badges, and the agent-terminal revival snapshots.
- **Desktop-only affordances worth porting despite the cost**: the file tree (read-only + attach), the review pane's diff (read-only + stage/revert with confirmation), the chat items pane, and the session picker.
