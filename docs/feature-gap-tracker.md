# 桌面版 1:1 對齊 — 缺口追蹤

來源：兩個 explore 代理交叉比對 .reference/hermes-agent/apps/desktop/src 與 HermesIOS/（2026-12-10）。
本檔是「還沒補」的清單；補完一項就把該項搬到「已補」並註明驗證方式。

## A 聊天區（阻斷級）

| # | 功能 | 桌面版依據 | iOS 現況 | 狀態 |
|---|---|---|---|---|


## B 聊天區（表現不同）

| # | 功能 | 桌面版依據 | iOS 現況 | 狀態 |
|---|---|---|---|---|
| B7 | 對話／語音狀態 pill | lib/wake-indicator.ts:5 | 無語音子系統（wake-indicator 依賴桌面原生 wake-word 與語音狀態，經 window.hermesDesktop bridge 推送） | 不可移植 |

## C 側邊欄／會話管理（阻斷級）

| # | 功能 | 桌面版依據 | iOS 現況 | 狀態 |
|---|---|---|---|---|
| C4 | 專案／工作區分組瀏覽 | sidebar/projects/workspace-group.tsx:88-249 | 已補（專案層級分欄＋資料夾與 worktree 子節點，對話清單已接線） | 已補 |
| C5 | 拖曳移動會話到分組 | app/chat/session-drag.ts:129,391 | 已補（拖曳把手＋專案標頭與資料夾為放置目標，寫入與 C3 的「移到專案」相同） | 已補 |
| C9 | 背景完成未讀點 | store/session-unread.ts:82,264 | 已補（本機標記＋前景／背景切換的判定；開啟對話與「全部標為已讀」會清掉） | 已補 |

調研（2026-12-11）：C4–C6 依賴桌面版 sidebar/projects 的專案樹與工作區模型（23 個檔案：project-menu、worktree-dialog、workspace-group／header、gateway-project-rows／tree 等）與閘道器的專案契約——PATCH `/api/sessions/{id}` 已收 `project_membership`（web_models.py 的 ProjectMembershipEdit）、session 欄位有 `project_id`、session.create 收 `project_id`；屬多回合批次。C3 已補齊（見已補），C4 已補齊（專案層級的分欄、資料夾與 worktree 子節點的模型與畫面都已補，接線由協調者套用；見已補）；C5（拖曳移動）已補齊（拖曳把手＋專案列為放置目標，寫入與 C3 同一組，見已補）；C6（worktree）已補齊（見已補）。

## D 設定分頁（阻斷級）

| # | 功能 | 桌面版依據 | iOS 現況 | 狀態 |
|---|---|---|---|---|

## E 側邊欄（表現不同）

| # | 功能 | 桌面版依據 | iOS 現況 | 狀態 |
|---|---|---|---|---|


| E8 | 新會話可指定模型／工作目錄 | nav-items.tsx:19-24, simplified-new-session.tsx:165 | 已補（新對話表單：模型＋工作目錄；入口在輸入框、抽屜與對話清單） | 已補 |


## G 其他桌面版功能（2026-12-12 重新稽核新發現）

| # | 功能 | 桌面版依據 | iOS 現況 | 狀態 |
|---|---|---|---|---|
| G1 | YOLO 核准繞過（每場對話／全域） | lib/yolo-session.ts:17,41 | 已補（全域：安全性頁的開關寫 approvals.mode；單場：狀態頁的 YOLO 開關寫 config.set key=yolo、讀 session.info 的 yolo）；線路為源碼級覆蓋：probe-session-info-contract.py 核對 session.info 鍵名（yolo／approval_mode／stored_session_id）、store 的 reportedID 歸屬優先、config.set 寫入與 {value} 回執解析在手機端源碼裡與閘道器契約一致（0 failures）；執行期行為仍未實機驗證（無模擬器） | 已補 |
| G2 | 全域命令面板 | app/command-palette/index.tsx:1-60 | 已補（聊天頁工具列的「命令」按鈕：可搜尋的命令面板——開新對話、開啟對話、八個常用設定頁快速開啟）；手機沒有 ⌘K，入口改成按鈕，指令集挑手機可達的 | 已補 |
| G3 | 轉錄內頁內搜尋 | lib/find-in-page-scope.ts:1-30 | 已補（聊天頁的搜尋列：範圍是正在讀的這場對話，命中的是訊息） | 已補 |
| G4 | 多連線登錄檔／多閘道器切換 | app/chat/sidebar/connection-switcher.tsx:33 | 已補（連線頁「閘道器」區：本機連線登錄檔——新增／編輯／刪除／點一下切換，位址與金鑰寫入「伺服器」並重新連線；每組金鑰各存金鑰圈獨立帳號，首次載入從現有單一連線播種；手動改「伺服器」後核記號會重新對齊生效中的那組）；畫面互動未實機驗證 | 已補 |
| G5 | 對話字型族選擇器（desktop.font_family） | app/settings/chat-font-setting.tsx:24 | 已補（外觀頁「文字與回饋」的「字型」選擇：預設／系統字體／Oswald／JetBrains Mono，套在聊天頁訊息內文）；本機偏好（UserDefaults），不同步 desktop.font_family，桌面版建議清單裡手機載不到的字型不提供 | 已補 |
| G6 | 自動封存保留策略（sessions.auto_archive） | app/settings/auto-archive.ts:22,47,72 | 已補（工作階段頁的「自動封存」開關＋週期選擇器；設定頁的「已封存對話」清單可取消封存或永久刪除） | 已補 |
| G7 | 憑證保險庫（Bitwarden／1Password／本機） | app/settings/vault-settings.tsx:40 | 已補（設定→代理群組的「憑證保險庫」頁：閘道器 vault RPC——清單／新增／刪除、來源開關與解鎖鎖定、登入付款地址三類新增表單比照桌面版；密鑰只進不出，詳情頁只顯示後端肯說的中繼資料；桌面特有的 vault.preview.fill 未移植）；解碼探針 scripts/probe-vault-decode.swift 0 failures；畫面互動未實機驗證 | 已補 |
| G8 | Markdown 數學公式渲染 | components/assistant-ui/markdown-text.tsx:81 | 已補（自製子集渲染器：$$…$$ 區塊與純公式段落走 LaTeXDisplayView——分數上下結構加橫線、根號加頂線、無 Unicode 字元的上下標用基線偏移、希臘字母與運算子靠符號表、過長可橫向捲動；句內 $…$ 用 Unicode 近似所以文字保持流暢可選取；$5 金額、程式碼區塊、程式碼跨度、\\$ 跳脫都不受影響）——不是 KaTeX：禁第三方相依、子集自製（矩陣、cases、對齊環境不支援）；解碼探針 scripts/probe-latex.swift 22 項 0 failures；算出的畫面未實機驗證 | 已補（子集） |
| G9 | 回合進行中送出＝排入佇列（忙碌送出路徑） | app/chat/composer/busy-submit-state.ts:44-49 | 已補（輸入框的「排入佇列」按鈕＋鍵盤送出都會排進閘道器的 FIFO） | 已補 |

重新稽核（2026-12-12）用**現在的 iOS 原始碼**對照桌面版（舊 tracker 是 2026-12-10 的盤點，已過時）：除上表八項，另有九項是 tracker 未記錄但 iOS 端已有（用量頁、委派模型路由、星圖、收件匣、命令中心、素材庫、對話產出物索引、會話匯入、代理 todo 面板），十項狀態過時。**G8 受契約 §0 規則 1 限制**（禁止第三方相依）：SwiftUI 沒有原生 LaTeX，要嘛自製解析器、要嘛內嵌 JS 引擎。

## F slash 指令未移植項（2026-12-11 全數已補）

| # | 功能 | 桌面版依據 | iOS 現況 | 狀態 |
|---|---|---|---|---|

## 已補（不要重做）

七項缺陷、子代理、歷史分組與收合、Markdown 表格、背景程序卡、捲動釘選、24 小時以上日期分組、
slash 指令本地分派、Telegram 快速設定、技能市集 hub、設定檔封存、工具集 post-setup、
訊息目錄安裝、記憶提供者 OAuth、session 寫入帶身分、最後八個端點、專案分組與分組模式、
通知與音效設定、工作樹、專案樹的資料夾與工作樹子節點、繼續上次對話與切換設定檔、篩選與顯示面板、排入訊息佇列面板、
YOLO 與自動封存、新對話可挑模型與工作目錄、多閘道器切換（本機連線登錄檔）、憑證保險庫（閘道器 vault RPC）、數學公式渲染（自製 LaTeX 子集）。

**訊息層操作（2026-12-10，A1／A2／A3／B1）**：長按選單 `MessageActionMenu`（Features/Chat/MessageActions.swift）
＋編輯器 `MessageEditSheet`＋`HermesStore.editTurn(turnID:)／regenerateTurn(turnID:)／branchFromTurn(rowID:)`。
按本機 id 定址；有 durable 列號時走圍欄 rewind（target_message_id＝使用者列）＋重送，串流中先
`interruptTurn()`（桌面版 interrupt-first，use-prompt-actions/index.ts:784）；無列號的失敗回合走純重送
（取代失敗氣泡，桌面版 planEdit／planReload 的 isFailedTurn 路徑）。deep-cut 確認沿用桌面版文案
（i18n zh.ts）；`rebindDurableRowIDs` 在結算後比對轉錄內容學列號。型別檢查 0 errors／22 warnings。
**已知差異**：帶附件的回合送出時 prompt 會附加 ref_text，內容比對學不到列號 → 該回合編輯走純重送
（可能產生重複回合）、分支不可用；桌面版靠 submit 收據的 survivor map 避開，手機版未解析收據。
實機長按互動與閘道器端到端待 `scripts/verify-ui.sh`。

**訊息反應（2026-12-10，A4）**：`HermesReaction`／`HermesTurn.reactions`（自 `display_metadata.reactions` 解析）
＋`HermesStore.reactToMessage`（`message.react` RPC：row_id 或 newest_role、tapback 語意）＋`message.reaction`
事件即時上色＋`ReactionBadges`／`ReactionPickerSheet`（QUICK_REACTIONS 六枚）＋外觀頁開關
（`AppSettings.reactionsEnabled`，預設關，只擋選擇器入口）。mock `message.react`＋轉錄合併已端到端實測
（/tmp/test_react_mock.py 13/13）。**待補（桌面版實際操作，非最終差異）**：「+」之後的完整 emoji 庫選擇器（需自帶 emoji 資料；
快捷列已覆蓋常用項）與雙擊加 ❤️ 手勢（use-message-reactions.ts isTapbackDoubleClick）。
型別檢查 0 errors／22 warnings。

**會話清單操作（2026-12-10，C1／C2／C7／C8）**：對話清單的長按選單與左滑現在提供
「標為已讀／未讀」（PATCH `unread` 帶圍欄身分，與桌面版 session-unread-remote.ts 同一金鑰）、
「從此處分支」（對任意 stored key 做 session.resume 取圍欄 → session.mutate `branch` → 開啟子
對話）、「取消封存」（已封存範圍裡封存動作轉為還原，#98813 共用語意），工具列「全部標為已讀」
清掉清單內所有未讀；開啟對話時自動標為已讀（clearUnreadOnOpen 語意）；unread 寫入帶 10 秒
write guard（比照桌面版 UNREAD_WRITE_GUARD_MS，`applyUnreadGuard` 讓剛寫入的值壓過進行中
列表頁的舊值）。mock 端到端實測 14/14
（/tmp/test_session_ops_mock.py：unread 圍欄 PATCH×3＋409 拒絕、branch 子對話具現化與開啟；
mock 的 branch 現在會複製父轉錄並建立子列，與真閘道器一致）。**待對齊（非最終差異）**：桌面版
「全部標為已讀」清的是繪圖器本機的背景完成未讀點（$unreadFinishedSessionIds，即 C9——手機版
已於 2026-12-12 移植）；手機版現在兩邊都清：閘道器水位與本機標記（水位的逐列切換與開啟自動
清除維持現狀，與桌面版一致）。桌面版開啟對話清整個會話家族，手機版清該列（家族譜系手機版
未建模）。
**已補**：C3（移到專案）、C4（專案樹）、C5（拖曳移動）、C6（工作樹）與 C9（背景完成未讀點）。

**「顯示更早」分頁（2026-12-11，A6）**：轉錄分頁狀態走閘道器的向後游標
（`pagination.has_more`／`next_cursor`；取頁用 `before_cursor`，不帶 offset／order——
真閘道 `_parse_before_cursor` 對兩者回 400，桌面版包裝 `api/sessions.ts` 同樣不送）。
`HermesStore.loadOlderMessages` 前置舊頁；`refreshTranscript` 換視窗時同步重讀分頁狀態；
`startNewSession`／開啟失敗清空。UI：轉錄頂部「顯示更早的訊息」邊緣按鈕（文案＝i18n zh.ts
showEarlier 轉繁體），滾動錨點在按鈕動作內（記列 → 載入 → 僅前置成功時 scrollTo）。
mock 分頁（offset／before_cursor／has_more／next_cursor）＋種子列序修正（背景程序卡以前
排在長回覆後，與列 id 時序相反）；端對端實測 22/22（/tmp/test_paging_mock.py）。
**已知差異（桌面版虛擬化產物，非最終定案）**：桌面版兩段式 showEarlier（先展開已
materialize 的 DOM 視窗、再抓取）——手機版一次渲染所載全部，只做抓取段；showNewer
（顯示更新的訊息）未移植，「回到最新」按鈕涵蓋跳回。型別檢查 0 errors／22 warnings。

**模型切換（2026-12-11，F4）**：聊天頁的模型選擇器（ModelPickerSheet；頂部模型入口與裸
`/model` 都會開啟）改走 WS `config.set`（key=model、value=`"<model> --provider <provider>"`、
scope 空＝session，持久性由閘道器決定）：有 live session 直接切換；忙碌且未確認→deferred
（下一回合開始生效，附提示）；高成本模型（claude-opus-5／gpt-6）未確認→confirm_required
（「切換模型？」確認框，取消則回滾）；無 live session 的 pick 存 `modelPickStash`，由
`session.create` 的 `model`／`provider` 帶入。設定頁的全域指派本就走 REST `/api/model/set`
（既有程式碼已送 scope）；本輪把 mock 的 scope 契約對齊真閘道器：缺 scope／provider／model
鍵→422、scope 值非法→400、auxiliary 空 task 重指派所有既有槽（有名 task 只改該槽）、只寫
provider／model、main 不受影響。mock 同時去重（模型三個 handler 與 ROUTES 各兩份）：
`r_model_set` 重寫、`r_model_options` 的 is_current 改動態計算並補 claude-opus-5／gpt-6、
新增 `STATE["auxiliary_tasks"]` 三槽種子（title／summarize／vision）讓 GET
`/api/model/auxiliary` 與設定頁同源。端對端實測 32/32（scripts/test-model-mock.py，隨庫
保存：REST scope 契約含 422／400／全槽重指派／有名 task，＋WS config.set 信封、4001／4002、
confirm 往返、deferred、create override）。**未移植（已知差異）**：`--once`／`--reasoning`／
`--global` flag、MoA／secondary 的 `--session` scope、`session.info` 事件的 model 重解析。
型別檢查 0 errors／22 warnings。

**標題列工作階段動作選單（2026-12-11，A9／B10）**：聊天頁標題列的 ⋮ 選單現在包含目前對話
的動作——桌面版 chat-header 把標題包進 session-actions-menu，手機版把相同動詞放進標題列的
溢位選單：重新命名（alert，寫回後 loadSessions 刷新）、置頂／取消置頂、標為已讀／未讀
（envelope 圖示方向＝寫入方向，與清單頁相同）、複製 ID、**從此處分支**（session.mutate
branch，開啟子對話並提示）、匯出（JSON 暫存檔＋分享面板，與資訊頁相同）、封存／取消封存
（共用語意 #98813）、刪除（確認框；destructive 語意）。桌面版選單的表面型項目（在終端機中
開啟、新視窗、移到專案、顏色色票）在手機版沒有對應表面，未移植。寫入路徑全部沿用既有機制
（fenced mutateSession、unread 寫入護衛、branch、deleteSession），已由 C 批次端到端覆蓋；
本輪是純 UI 表面，型別檢查 0 errors／22 warnings。

**推理顯示、工具列操作與被拒回合（2026-12-11，B2／B5／B8）**：B2 — 外觀頁新增「顯示推理區塊」
開關（`AppSettings.showReasoning`，預設開＝桌面版 `display.show_reasoning` 的 DEFAULT_CONFIG），
關閉時推理區塊不渲染；「思考過程」標題改桌面版 ThinkingDisclosure 的四態：串流中「思考中」、
完成後「已思考」（無可測耗時）／「思考了片刻」（<1 秒）／「思考了 Ns」（Ns／M:SS 照
activity-timer 的 formatElapsed）。耗時是即時量測：store 記錄推理第一個 delta 到第一個文字／
工具事件（或回合結束）的間隔，存進 `HermesTurn.reasoningDuration`；重載的既有回合沒有量測、
顯示「已思考」，與桌面版「沒有 measured duration 就報已思考」相同。B5 — 工具列長按選單
「隱藏這列工具」（桌面版是 hover 的 X；tool-dismiss.ts 語意：只存於本次 app 工作階段、
重載還原——`dismissedToolRows` 在 store，openSession／startNewSession／refreshTranscript
清空）；工具輸出長按「複製輸出」（收合狀態下的一鍵複製；展開後仍有原生文字選取）。B8 —
`display_kind=content_refused` 的回合不再落成一般系統訊息：`HermesTurn` 解析
`display_metadata.content_refused.notice`，MessageRow 畫桌面版 ContentRefusedNote 的對應物
（右對齊虛線灰卡、原文灰化、盾牌圖示＋提示文案、不可編輯無反應徽章；notice 缺省時用
zh.ts contentRefusedNotice 轉繁體）。桌面版未移植：collapsedByDefault 子設定、推理區塊的
即時預覽滾動跟隨（桌面版虛擬化產物）。型別檢查 0 errors／22 warnings。

**卡住的對話與插件卡片（2026-12-11，A7／A8）**：開啟對話先重試三次（間隔 300 毫秒，對齊桌面版
宣告卡住前的重試），仍失敗就立閂 `resumeExhaustedSessionID`，聊天頁蓋上不透明覆蓋層（標題
「無法載入這個對話」、說明「與這個對話的連線失敗，自動重試已停止。請確認閘道器正在執行，
然後重試。」、按鈕「開始新對話」與「重試」；文案取自 i18n zh.ts 的 resumeStrandedTitle／
resumeStrandedBody／resumeRetry／errorStartNewSession 轉繁體）。重試走 `retryResume()`（清閂後
重開同一 stored key）、成功開場自動清閂、`startNewSession` 也清——與桌面版
resume-exhausted-overlay.tsx 的兩條出路相同；輸入框被不透明覆蓋層蓋住（桌面版同樣把 composer
藏在牆下）。**A8 判定為不需改碼**：`plugin_card` 是 durable 列，桌面版要桌面插件認領 directive
才渲染成卡片，**沒有插件認領時顯示該列的文字**（plugin-card.tsx:10-12、transcript-directive.tsx:122-125）；
手機沒有插件宿主，`transcript(from:)` 對非 tool 列一律建回合並取 resolvedText，走的正是桌面版
自己的純文字回退。認領式 directive 渲染需桌面插件宿主，**不可移植**（已記錄）。型別檢查
0 errors／22 warnings。

**工具列語意標題（2026-12-11，B3）**：新檔 `Features/Chat/ToolTitleModel.swift` — 23 個已知工具
（TOOL_META 的圖示轉 SF Symbols：globe／questionmark.circle／clock／pencil／terminal／photo／
folder／brain.head.profile／doc／magnifyingglass／eye／wrench.and.screwdriver）與 zh-hant_assistant.ts
assistant.tool.titles 的 done／pending 文案（官方繁體語系，如「已讀取檔案」「正在讀取檔案」；
初版以 zh.ts 手動簡轉繁，本輪對齊官方字串：cronjob 工作、execute_code 腳本、memory 儲存至、
terminal 指令）。
ToolCallCard 改收 `output` 參數：標題＝語意標題（有結果或 succeeded 用 done 文案、否則
pending），圖示＝工具自己的圖示（不再是狀態圖示），色號與標籤改依狀態推導（新增「提示」
「警告」兩態：read_file 的「File not found」→提示、memory 失敗→警告、其餘失敗→失敗；
無結果時依 call.state）。Subtitle＝目標推導（read_file→basename＋L{offset}[-{offset+limit-1}]、
terminal／execute_code→指令首行、edit／write／patch→basename、web_search→query、
web_extract→url、search_files→query／pattern、list_files→path）。未知工具走桌面版 titleForTool
回退：去 browser_／web_ 前綴、底線分字大寫組句（browser_fetch_data→Browser Fetch Data），
執行中加「正在執行」與前綴（瀏覽器／網頁）。ToolActivityStrip 直播條同步用語意標題。
無 Core 變更→無契約例外。**未移植（已知差異）**：terminal「僅 exit code 1」的提示態
（需要 exit-code 結果結構）、readFileLineLabel 的 content 行號解析分支。型別檢查
0 errors／22 warnings。

**工具執行分組（2026-12-11，B4）**：新檔 `Features/Chat/ToolRunGroup.swift` — 桌面版工具分組的
鏡像：`splitRunItems`（卡片工具＝edit_file／patch／write_file＋clarify／delegate_task／
image_generate／manage_catalog／manage_connections／set_theme／setup_beat，就地渲染；其餘按序
拆成 run，空名當卡片），`summarizeToolRun` 鏡像（10 類固定次序 edit→explore→search→read→
browse→interact→analyze→run→delegate→other，單項目標子句：指令首行、「查詢」、URL 主機、
檔案basename，多項計數子句，live 時最近一個未完成呼叫的類別用現在時，失敗計數suffix 依
zh-hant failedOne／failedMany），`ToolCallFeed` 取代 assistantTurn／toolTurn 兩處原有的
ForEach（先排除隱藏列再分組），`ToolRunGroupView`＝摘要列（N 個步驟＋時長＋chevron，
預設收合，live 顯 PulseBars、完成顯綠勾）展開後是原來的工具列。單一呼叫的 run 不加標頭
（count>1 閘門）。**未移植（已知差異）**：桌面版摘要文案是英文字面量（CATEGORY_COPY 無
i18n），iOS 版依 UI 文案要求建繁中類別文案、子句以「、」連接且無 lowerFirst；
summarizeShellCommand 簡化為指令首行；live 單行 ticker 未移植（ToolActivityStrip 涵蓋
即時旁白）；representedByApproval／recordView／showToolActivity 設定（display.tool_progress）
／silent 工具（todo 桌面版 hoist 到面板）未移植；展開狀態是 app 工作階段的 @State
（桌面版持久化到 store）。型別檢查 0 errors／22 warnings。

**時間軸軌（2026-12-11，A5）**：新檔 `Features/Chat/ThreadTimeline.swift` —
桌面版 thread/timeline.tsx＋timeline-rail.tsx＋timeline-data.ts 的鏡像。`TimelineData`
（純函式：user 訊息派生 TimelineEntry；空白合併、超過 120 字以 … 結尾；跳過空文字與
整列的 `[IMPORTANT: Background process …]` 背景程序通知＝PROCESS_NOTIFICATION_RE）。
`TimelineRailView`：右緣覆蓋、垂直置中，高度 min(n×7pt、畫面一半)＝桌面版
min(entries×0.4375rem, 50%)；tick＝8×1pt Capsule，非作用 textTertiary 0.65、
作用 accent 色；點一下跳到該則訊息（scrollTo .top）；long-press 選單顯示
preview＝hover tooltip 的手機對應；軌道自動把作用中的 tick 帶進視野。
ChatHomeView 接線：user 列經 UserRowFrameReporter 回報座標（錨點 preference，
桌面版用自己的方式做同一類量測）；作用 tick＝最後一個越過視口頂端的 user 列、
皆未越線時取第一列（桌面版規則的近似）；軌道可見時轉錄內容加 26pt 右內距讓
內容避開軌道。**顯示設定**：外觀頁「顯示時間軸軌」開關（`AppSettings.showTimelineRail`，
預設開＝桌面版 hideThreadTimeline 預設 false 的 show 形式；桌面版 store/thread-timeline.ts、
外觀設定 UI「隱藏對話時間軸列」與 timeline.tsx 的 gate 都有對應），gate 軌道與右內距。
型別檢查 0 errors／22 warnings。**未移植（已知差異）**：EARLIER_TIMELINE_ID
「顯示更早」tick 與分頁整合（「顯示更早的訊息」按鈕已涵蓋）、hover 時 bar 的粗細
變化（timelineBarWidth，手機無 hover）、busy 動畫、keyboard 導航（桌面版
ArrowUp/Down/Home/End）、virtualizer（iOS 用 LazyVStack）、桌面版 activeIndex
的精細規則（以「越過頂端最後一列」近似）。
**提示釘選（2026-12-11，B6）**：桌面版的 sticky prompt clip 實際是「提示釘選」機制
（store/prompt-pin.ts：$promptPinned 預設 true，只有明確的 false 才取消；釘選鈕在 user 氣泡的
觸控動作上，locale 為 pinPrompts「固定提示」／unpinPrompts「取消固定提示」；未釘選時
user-message-root 帶 data-prompt-unpinned 且不跑 clip）。iOS：新檔 `Features/Chat/PromptPin.swift`
——`PromptPinState`（@Observable，UserDefaults hermes.promptPinned，預設開）＋`PinnedPromptBar`
（釘住的提示列：右對齊的提示氣泡＋取消固定按鈕，底色不透明讓捲過的列被蓋住＝桌面版 clip 的作用）。
開關接在 user 訊息的長按選單（桌面版觸控釘選鈕的手機對應）；ChatHomeView 用 A5 的列座標
（UserRowFramesKey）判斷「最新越過視口頂端的使用者訊息」，越線時在轉錄頂端顯示釘住的提示列；
座標改為合併而非取代（列滑出 lazy stack 後仍保留最後位置）。
**未移植（已知差異）**：桌面版每個 user 訊息各自 position: sticky 且以 CSS clip-path
逐框裁切被蓋住的內容（iOS 沒有 sticky 位置，改以釘住的提示列＋不透明底色覆蓋）；桌面版的 clip
逐捲動影格寫 --sticky-prompt-clip 與邊緣淡出（--sticky-prompt-edge，MIN_EDGE_VISIBLE_PX）；
desktop classic shell 一律釘選（$promptPinActive 只在 redesigned shell 聽 toggle），
iOS 一律走可切換的行為。型別檢查 0 errors／22 warnings。
**子代理交付通知（2026-12-11，B9）**：新檔 `Features/Chat/AgentDelivery.swift` — 桌面版
agent-delivery.tsx＋user-message.tsx 的 AGENT_MESSAGE_RE 鏡像。`AgentMessageSignature.parse`
（解析代理簽署的三種形式：Message from 🤖 <sender>、@handle(@connection)、
[Message from agent 'x']，取寄件者、handle 與內文）：使用者角色的列若是代理簽署，就不再畫成
藍色氣泡，而是置中的小字通知「來自 <sender> 的訊息」＋可展開的內容（桌面版 AgentMessageNote；
iOS 沒有 profiles.get_asset 的頭像解析，用 🤖 圖示）。`AgentDelivery`（投遞指令偵測：
hermes -p <target> chat … -q "Message from …"；回覆取 output、JSON 包裝時解開、去掉
session_id 行）：終端機列若是投遞指令，改畫收據「正在傳訊給 <target>…」／「已傳訊給 <target>」
＋「來自 <target> 的訊息」可展開內容（桌面版 AgentDeliveryNotice）；失敗的投遞仍走一般工具列。
兩條 regex 以桌面版測試案例驗證（agent-delivery.test.tsx 的投遞案例 6 筆、簽署案例 4 筆全過）。
桌面版這些文案是硬編碼英文，iOS 依 UI 文案要求用繁中。**未移植（已知差異）**：代理頭像
（profiles.get_asset 頭像解析）、assistant-message 的 dispatchedTo（桌面版在我們主動投遞給該
代理時隱藏助理列的署名——iOS 的助理列本來就不顯示署名）。型別檢查 0 errors／22 warnings。
**設定 Chat 分頁（2026-12-11，D1）**：桌面版 settings/constants.ts 的 chat 區段四個鍵
（display.personality、timezone、display.show_reasoning、agent.image_input_mode）與
config-subpages.ts 的兩個子頁（行為／附件）。iOS：新檔 `Features/Settings/ChatSettingsView.swift`
＋設定首頁「代理」群新增「聊天」入口。時區與圖片附件沿用既有的 schema 驅動欄位元件
（`SettingsConfigField`：toggle／number／choice／text，選項以閘道器 schema 為準；
image_input_mode 沿用桌面版的 ENUM_OPTIONS 覆寫 auto／native／text，schema 宣告 select 時以
schema 為準）。人格是專屬選擇器：內建 14 個名單（lib/personalities.ts）＋config 的
personalities／agent.personalities 自訂名，過濾執行期視為「無人格」的中性拼法
（''、none、default、neutral；foldPersonalityName 的 trim＋lower），閘道器目前持有的值
即使不在清單也保留在選項裡。推理區塊開關**同時寫共享設定與手機本機開關**
（`config.set` ＋ `AppSettings.showReasoning`）：桌面版這列寫的是共享 config，而手機的
推理顯示由 B2 的本機開關把關，只寫共享值的話手機畫面不會變；外觀頁的開關仍只管手機。
文案取自桌面版繁體語系（人格／時區／推理區塊／圖片附件與四段說明）。型別檢查
0 errors／22 warnings。**未移植（已知差異）**：人格的自訂新增／編輯／刪除對話框
（桌面版 PersonalityField 可建立 personalities 項目）、時區的時區清單選擇器。
**設定 Workspace 與 Browser 分頁（2026-12-11，D2／D4）**：桌面版 settings/constants.ts 的
workspace 區段（terminal.cwd、desktop.repo_scan_enabled、desktop.repo_scan_roots、
desktop.repo_scan_exclude_paths、code_execution.mode、terminal.persistent_shell、
terminal.env_passthrough、file_read_max_chars）與 browser 區段（browser.use_real_profile、
browser.allow_private_urls、browser.auto_local_for_private_urls），各拆成 config-subpages.ts
的子頁（專案與探索／Shell 環境／檔案與執行；瀏覽器設定檔／本機與私人網址）。iOS：新檔
`Features/Settings/WorkspaceSettingsView.swift`＋`Features/Settings/BrowserSettingsView.swift`
＋設定首頁「代理」群兩個入口；`SettingsSupport.swift` 新增共用的 `SettingsConfigListField`
（清單型欄位：新增／移除項目）並補 `SettingsFieldFallback` 的型別表（這些鍵在舊閘道器沒有
schema 時仍有對應型別）。code_execution.mode 沿用桌面版 ENUM_OPTIONS（project／strict，
schema 宣告 select 時以 schema 為準）。文案取自桌面版繁體語系。型別檢查 0 errors／22 warnings。
**已知呈現差異**：清單型欄位（掃描根目錄、排除路徑）以新增／移除的清單呈現，工作目錄以
文字欄位輸入。
**設定 Safety 分頁（2026-12-11，D3）**：桌面版 settings/constants.ts 的 safety 區段
（approvals.mode、approvals.timeout、approvals.mcp_reload_confirm、command_allowlist、
security.redact_secrets、security.allow_private_urls、checkpoints.enabled），拆成
config-subpages.ts 的三個子頁（核准／隱私與網路／檢查點）。iOS：新檔
`Features/Settings/SafetySettingsView.swift` ＋設定首頁「代理」群入口；
`SettingsSupport.swift` 補 `SettingsFieldFallback` 的型別表（approvals.mode 為 manual／
smart／off、approvals.timeout 為數值、approvals.mcp_reload_confirm 為開關、
security.redact_secrets 與 security.allow_private_urls 為開關、checkpoints.enabled 為開關）。
approvals.mode 沿用桌面版 ENUM_OPTIONS（manual／smart／off，schema 宣告 select 時以 schema
為準）。文案取自桌面版繁體語系（批准模式／批准逾時／確認 MCP 重新載入／指令允許清單／
遮蔽密鑰／允許私有 URL／檔案檢查點，以及批准模式、批准逾時、遮蔽密鑰、檔案檢查點四段
說明）。型別檢查 0 errors／22 warnings。
**設定 Sessions 預設工作目錄（2026-12-11，D6）**：桌面版 other-subpages.ts 的 sessions 子頁
有「封存與保留」與「預設工作目錄」；後者由桌面版主機端設定記住
（store/session.ts workspaceCwdKey、sessions-settings.tsx DefaultProjectDirSetting），建立新
工作階段時用 session.create 的 cwd＋cwd_explicit 帶過去（session-create-request.ts；閘道器
的 cwd 必須是存在的絕對路徑，gateway/session_policy.py:458-460）。iOS：新檔
`Core/Storage/SessionWorkspace.swift`（按連線分開記住）＋
`Features/Settings/SessionsSettingsView.swift`（路徑輸入、閘道器目錄瀏覽器、清除）＋設定首頁
「代理」群入口；`HermesStore` 建立工作階段時帶上 cwd＋cwd_explicit，閘道器因該目錄拒絕時
清掉記憶並不帶 cwd 重試一次（契約第九處例外）。儲存前以閘道器的 `/api/fs/list` 驗證目錄
存在（閘道器回 ENOENT／ENOTDIR／EACCES）。假閘道器加上同一條檢查，
`scripts/probe-session-cwd.py` 驗過：壞 cwd 被拒（4001 invalid_params）、好 cwd 與無 cwd 都
成功。**已知呈現差異**：桌面版的主機資料夾選擇器在 iOS 改用閘道器自己的目錄瀏覽；「封存與
保留」在 iOS 已有（對話清單可切到已封存範圍），不另設子頁。

**slash 指令：引導、排入與用量報告（2026-12-11，F1／F2／F3）**：桌面版的 `/steer` 導正進行中
的回合（`session.steer`，runtime id＋整數 `execution_generation`，
gateway/session_busy_controls.py:193-234；桌面版協定層注入 generation，
canonical-protocol.ts:425-431），`/queue` 把訊息放進 owner 的持久 FIFO（`prompt.submit` 帶
`queued: true`，hermes_cli/gateway_queue.py:1-13——Ink 與 Desktop 排入忙碌輸入的同一路徑），
`/usage` 顯示 owner 的用量報告（`slash.exec` command "usage"，回應
`{"type": "exec", "output": …}`，gateway/session_commands.py:481）。手機版以前把三個都當普通
提示詞送出。現在 `HermesStore.runSlash` 本地分派：引導接受時顯官方 zh-hant 文案
（steerQueued／steerNoActiveTurn／steerRejected，zh-hant_session_commands.ts），沒有進行中
回合或遭拒時改走排入路徑；`/queue` 的成功以收據的 `status` 為準——閘道器對 `prompt.submit` 的契約只有四種狀態
（tui_gateway/contracts/prompt_voice.py:54-82）：`queued`（排進擁有者的 FIFO；admission id 只有
轉送擁有者時才有，tui_gateway/methods_prompt.py:778）、`streaming`（這場對話本來是閒置的，
閘道器直接把它跑起來，tui_gateway/methods_prompt.py:1011）、`steered`／`redirected`（套用到
正在跑的那一輪）。手機的 `readQueueReceipt` 照這四種分流：只有 `queued` 會進鏡像 `queuedPrompts`
（供計數與佇列面板顯示；裸 `/queue` 顯「N 則排隊
訊息」），回合結束時鏡像移出頭一筆；`/usage` 原樣顯示閘道器的 `output`。提示文字以 50 字
截斷（桌面版 PREVIEW_CHARS）。假閘道器加上同一條線路（`session.steer` 缺整數 generation 回
4001、`prompt.submit` 的 `queued:true` 在忙碌時回 status 且不建使用者列、閒置時直接跑起來回
streaming、`slash.exec` 回 output）；`scripts/probe-slash-queue.py` 五項全過（閒置時排入讀
streaming、忙碌時排入只回 queued 不帶 admission id、steer 帶 generation、steer 缺 generation 被拒、
usage 報告）。**已知差異（2026-12-12 已補上佇列面板；閘道器的三個動作仍未補）**：桌面版的排隊訊息有可編輯的佇列介面（composer-queue、queueEdit 文案），手機版已接上唯讀鏡像——輸入框上方多一條「已排隊 · 本輪結束後傳送 · N 個排隊中」的橫條，點開是佇列面板（每一列照桌面版呈現：對話泡泡圖示、內容預覽、可展開／收起），也可把某列文字帶回輸入框改寫（面板會提醒閘道器裡排隊的那一份仍會在回合結束後送出，避免送出兩次）；但閘道器那三個動作（刪除／立即送出／就地改寫）還沒接上（閘道器的 `prompt.cancel`／`prompt.replace_queued`／`prompt.resume_queue` 都在，等對話層留住每列的識別碼）；**忙碌送出的缺口已補（2026-12-12）**：回合進行中時輸入框多了一顆「排入佇列」按鈕（桌面版的 busy Send 也是這樣——busyAction 變成 queue，`busy-submit-state.ts:44-49`），鍵盤上的送出同樣會排入；訊息交給閘道器的持久 FIFO（`prompt.submit` 帶 `queued: true`），等這一輪結束後依序送出，對話裡留下一則「已排入佇列」的提示，佇列面板也會多出一列；桌面版 steer 接受後會把目前的即時回覆封層（sealLiveStream），手機版沒有對應動作；佇列計數
是近似鏡像（閘道器的 Stop 扣住佇列或 drain 提前取走時，計數會漂移）。型別檢查 0 errors／22
warnings。

**背景完成未讀點（2026-12-12，C9）**：桌面版的未讀有兩個光源
（apps/desktop/src/store/session-dot-state.ts:18-21）：執行期的暫態標記（一輪在背景跑完、
而那個視窗沒在看它，$unreadFinishedSessionIds）與後端推導出的水位（row.unread，會留著、
每個畫面都看得到）。手機版的水位那一半早就在：閘道器由 last_read_at 推導（persistence
sqlite `session_unread`：「活動晚於 `last_read_at` 即未讀；NULL＝從未記錄＝已讀；0＝未讀」，
訊息路徑不寫旗標），`finishTurn` 先以 `setUnread` 保持目前對話的水位為最新再重載清單。
這次補的是暫態那一半的本機版：新檔 `Features/Sessions/SessionFinishedUnread.swift`
（@Observable ＋ UserDefaults，依設定檔分桶，對應桌面版的 `$unreadFinishedMarkers`，
apps/desktop/src/store/session-unread.ts:82-85）。判定點放在 App 的前景與背景交界
（`App/RootView.swift` 的 `scenePhase`，契約 §0 例外第十七處）：離開前景時記住當下正在跑的
對話（列上的 `is_active`，即手機版的 `.busy` 態），回到前景時重讀清單，把「本來在跑、
現在閒置」的對話標成背景完成——正在讀的那一場不算（桌面版的 focused 對話同樣不算，
apps/desktop/src/store/session-states.ts:857）。有本機標記的對話會畫未讀點，即使閘道器水位說
已讀；對話顯示在聊天頁上時才會清掉該列的標記（聊天頁按對話代號與是否為選取分頁判斷：從各清單開啟會切到聊天頁所以會清掉，也涵蓋閘道器分支出來的子對話；從其他分頁開啟、還沒切到聊天頁的會留著標記直到讀者抵達聊天頁），「全部標為已讀」除了清
閘道器水位也清本機標記（桌面版的 ackAllSessionsRead，
apps/desktop/src/store/session-unread.ts:458-463）。探針 `scripts/probe-session-unread.py`
六項全過（0.0 水位＝未讀、NULL＝已讀、PATCH 兩方向、標為已讀後新活動重新點亮）。型別檢查
0 errors／22 warnings。
**已知差異**：桌面版的點亮點是 busy→idle 的**即時**邊沿（socket 的 busy 轉態，
apps/desktop/src/store/session-states.ts:806-830），手機沒有跨對話的即時狀態，所以只在
前景與背景交界判定——App 留在前景時，其他對話跑完的列要等下一次刷新（自身回合結束、
抽屜展開或回到前景）才亮；桌面版的標記存的是 durable 對話代號（壓縮會換代號，標記要跟著
走），手機版用閘道器的 stored key，家族譜系手機版未建模；桌面版對訊息平台列只認即時標記、
水位不參與，手機版的對話清單沒有訊息平台列。
**未驗證**：未讀點與前景／背景判定是畫面互動，這個沙箱沒有模擬器、也沒有 XCTest 模組，
行為本身沒有跑過——未讀點的畫法沿用既有元件，資料流（標記 → 列的 isUnread → 圓點）與
桌面版一致，但沒有實機驗證。

**移到專案（2026-12-11，C3）**：桌面版的對話選單有「移到專案」子選單
（session-actions-menu.tsx 的 MoveToProjectItems）：挑一個專案，這場對話的工作目錄換成專案的
根資料夾，並把專案記在對話上。iOS：新檔 `Features/Sessions/HermesProjects.swift`（專案模型
＋專案清單 sheet）＋ `HermesStore.loadProjects`（`projects.list`）＋ `moveToProject`／
`detachFromProject`；對話清單的長按選單多了「移到專案」（已經在這個專案的對話與沒有資料夾的
專案不列出，已經在專案裡的對話可以「移出專案」）。寫入與桌面版同一組：工作目錄用
`session.workspace.move`（以儲存的對話代號帶新的 cwd）＋ 帶身分的 `session.mutate`
（sidebar 動作的 `project_membership`：assigned 帶 project_id、detached 不帶；閘道器照
`parse_project_membership` 驗形狀，未知或已封存的專案回 invalid_project）。假閘道器加上同一條
線路（projects.list、session.workspace.move、PATCH 的 project_membership 驗形狀與拒絕）；
`scripts/probe-projects.py` 七項全過（專案清單含已封存、工作目錄移動、歸屬寫入、形狀錯誤
拒絕、未知專案拒絕、已封存專案拒絕、離開專案）。**已知差異**：桌面版的專案清單來自
projects.tree（含 repo 與 lane 結構），手機版讀 projects.list（專案與其資料夾）——對話列自帶
`projectID`，分組用不到 lane；桌面版的拖曳（C5）等專案分組的畫面存在才有意義。型別檢查
0 errors／22 warnings。

**分組模式（2026-12-11，E2；C4 部分）**：桌面版的側邊欄篩選選單可以決定對話怎麼
分組（filter-menu.tsx 的分組模式：date／profile／project／status），iPhone 版只有依日期。iOS：新檔
`Features/Sessions/SessionGroupModes.swift`（`SessionGroupingMode` 四種模式＋`SessionGroupingStore`
（UserDefaults `list-grouping`，對話清單與聊天抽屜共用））＋ `SessionGrouping` 的專案／設定檔／
狀態三種分組；`SessionSupport.swift` 的 `SessionGroup` 由帶 `bucket` 改成 `key`／`title`／`isHead`／
`items`（四種分組共用同一種組別，日期的日曆順序另記在分組函式裡）。工具列選單多了「分組」子選單
（對話清單與聊天抽屜都接上；桌面版本來就是同一個側邊欄）。專案分組依對話自己的 `projectID` 分欄
（閘道器把離開專案的對話記成空字串，手機視為沒有專案），沒有專案的對話另成一欄「未分組」；**不在
專案清單裡的專案也各自成欄**（清單還沒載回來、專案已封存或已刪除時，對話不會從清單消失）。設定檔
分組依對話的 profile，空的歸「預設」。型別檢查 0 errors／22 warnings。**已知差異**：桌面版的專案樹
含資料夾與 worktree 子節點（已隨 C4 補齊，見「專案樹的資料夾與工作樹子節點」一節）；狀態分組方面，桌面版的五個
分組是 needs-input／working／unread／draft／idle，手機端有其中四個（working／unread／draft／idle）
並多了一個自己才有的 failed，needs-input 在手機端沒有可讀的狀態，所以沒有這一欄；草稿桶在桌面版是
「開著但還沒送出任何一輪」的對話（store/session-states.ts 的 `$draftSessionIds`），手機版取「目前
開著、還沒有任何訊息」的那場對話——清單裡其他零訊息的對話歸閒置。

**通知與音效設定（2026-12-12，D5）**：桌面版有「桌面通知」與「聲音」兩個設定子頁
（apps/desktop/src/app/settings/notifications-settings.tsx:143），iPhone 版原本沒有。iOS：
新檔 `Features/Settings/NotificationSettingsView.swift`（一個頁面兩個 Section：桌面通知／
聲音）＋ `Features/Settings/NotificationCoordinator.swift`（權限請求、UNNotificationCategory
的「核准／拒絕」、派送守門、節流、靜默窗、提示音與觸感）＋ `Core/Storage/AppSettings.swift`
的三組本機偏好（對應桌面版的 `hermes:native-notifications`、`hermes.desktop.hapticsMuted`、
`hermes.desktop.completionSoundVariantId`；不寫進閘道器的共用設定，桌面版也不寫）＋
`Core/State/HermesStore.swift` 的四個派送點（回合完成、回合失敗、核准、澄清）與通知按鈕的
核准回覆（`answerApprovalFromNotification`：提示還在就走既有的 `respond`／
`approval.respond` 路徑，App 重啟後提示不在了才用通知帶的 session id 回退）。派送照桌面版
的順序（主開關 → 種類開關 → 重連後四秒靜默窗 → 一秒節流），提示音預覽繞過靜音。
**已知差異**：iOS 進入背景會掛起 App，websocket 事件收不到，所以手機是在 App 仍在前景
（事件送得進來）時派發本機通知；桌面版的「只在背景時推播」要閘道器端有 APNs，而參考庫
沒有任何 APNs 實作。桌面版的 14 個 WebAudio 合成音色無法在 iOS 原樣移植（AVAudioPlayer
需要音檔），收斂成四個系統音效（無聲／提示音／新郵件／輕觸），預設與桌面版相同。
背景工作完成、排程工作結果、額度提醒、外掛通知四種在手機端沒有事件來源，開關與文案保留。

**工作樹（2026-12-12，C6）**：桌面版的專案樹可以新增／移除工作樹、切換分支
（apps/desktop/src/app/chat/sidebar/projects/），iPhone 版原本只有唯讀清單。iOS：新檔
`Features/Sessions/GitWorktrees.swift`（模型＋`extension HermesClient` 的六個端點）＋
`Features/Sessions/WorktreeSheets.swift`（新增／切換／移除三張表）＋ `SessionsListView.swift`
的「依專案」分組欄位標題選單。全部走閘道器端 REST `/api/git/*`（branches、base-branches、
worktrees、branch/switch、worktree/add、worktree/remove），與桌面版同一組端點；身分成
字典送出，因為閘道器的 `worktreePath`／`existingBranch` 是 camelCase，而共享編碼器只會把
struct 的鍵轉 snake_case、不動字典的鍵（已實測）。移除時若 git 的訊息帶著 locked／
modified／untracked／dirty／contains 等字眼，會升級成「強制移除」的二次確認（與桌面版
同一組字）。新增工作樹成功後可以直接「在這個目錄開新對話」（記住工作目錄，下一次
`session.create` 以 `cwd`＋`cwd_explicit` 帶上）。假閘道器補上同一組路由與狀態，
`scripts/probe-git-worktree.py` 十項全過（列表欄位形狀、切換、未知分支拒絕、新增、重複
分支拒絕、camelCase 的 worktreePath 必填、鎖住的工作樹拒絕、強制移除）。**已知差異**：
桌面版的「開啟已簽出的分支」與「追蹤遠端」未移植（前者要在既有工作樹裡開對話，屬 Core
掛鉤；後者要 `gh` 與遠端憑證）；桌面版移除時還能「只從側邊欄隱藏軌道」，手機沒有側邊欄
軌道可藏，只做 git 移除。型別檢查 0 errors／22 warnings。

**專案樹的資料夾與工作樹子節點（2026-12-12，C4）**：桌面版的側邊欄在「依專案」分組時會把每個專案
展開成一棵樹——專案下面是資料夾（儲存庫），資料夾下面再掛它的分支軌道與工作樹（worktree）子節點，
每個軌道裡是那條軌道的對話；iPhone 版原本只有專案層級的分欄。iOS：新檔
`Features/Sessions/ProjectTree.swift`（閘道器的專案樹契約、節點模型、路徑比對、對話歸位、工作樹合併）
與 `Features/Sessions/ProjectTreeView.swift`（三層樹的畫面與節點收合狀態）；`SessionGroupModes.swift`
的專案分組多了一個 `tree` 參數，專案樹在場時由它決定對話歸屬與分欄標題。資料來源是閘道器的
`GET /api/profiles/projects/tree`（桌面版走 websocket 的 `projects.tree`，兩者同一個建構器：
tui_gateway/project_tree.py 的 `build_tree`），回應形狀照閘道器原樣解碼（`active_id`／
`scoped_session_ids`）。工作樹子節點用既有的 `/api/git/worktrees` 補齊（桌面版的
`mergeRepoWorktreeGroups` 也是這樣把工作樹併進樹裡）。對話歸位照桌面版的 live overlay：閘道器的樹
不帶對話列，所以手機用自己已載入的對話清單，依序看對話的專案歸屬、對話自己的 `projectID`、
資料夾最長前綴，決定它落在哪個專案與哪個軌道。三態齊備：讀取中用 `ProgressView`、失敗用
`InlineBanner`、沒有專案用 `EmptyStateView`。型別檢查 0 errors／22 warnings。
**已知差異**：桌面版用 websocket 推播專案樹的變更（`projects.tree`），iPhone 版走 REST 輪詢，樹不會
即時更新，要重載才會看到新的資料夾或工作樹；桌面版的專案樹還有「只從側邊欄隱藏軌道」與用拖曳搬移對話
（C5），手機版只有工作樹的新增／切換／移除。

**繼續上次對話與切換設定檔（2026-12-12，E9／E11）**：桌面版的外觀頁有「繼續上次對話」開關
（apps/desktop/src/app/settings/appearance-settings.tsx:107-146，寫閘道器共用設定
`display.resume_last_session`，閘道器預設 True，hermes_cli/config_defaults.py:833），側邊欄
有設定檔切換器（apps/desktop/src/app/chat/sidebar/profile-switcher.tsx）。iOS：新檔
`Features/Settings/ResumeLastSessionSettings.swift`（開關走 SettingsStore 讀寫閘道器共用
設定，不是裝置本機偏好）＋ `Features/Settings/ActiveProfileSettings.swift`（列出
`/api/profiles`、標示使用中、切換後重載）＋ `Core/State/HermesStore.swift` 的
`rememberedSessionID`／`rememberCurrentSession()`／`restoreLastSessionIfEnabled()`／
`setActiveProfile(_:)`。記住的對話代號存 UserDefaults 並按連線分開（照 SessionWorkspace 的
per-server scope），冷啟動在 `loadAll()` 尾端還原一次；閘道器上已經不存在的對話安靜略過
（不 raised 失敗牆）。

**切換設定檔的前提修正（第十四處 Core 例外）**：手機上每個畫面都自己建 `HermesClient`
（Features 底下 30 多個），原本 `setActiveProfile` 只改到 store 自己那一個，切換後設定、
檔案、例程、工作樹那些畫面仍會讀舊的設定檔。照認證權杖的做法（Core/Auth/HermesAuth.swift
的 `HermesCredential`），profile 改成**共用槽位**：新檔 `Core/Auth/HermesProfile.swift`
（`HermesProfile.shared`），`HermesClient.setProfile` 同時寫進共用槽位、`perform` 每次請求
先讀共用槽位再讀自己的值（`credential()` 同一個寫法），換伺服器時清掉（設定檔跟著伺服器
走）。型別檢查（暫存副本，Features/Sessions 還原成 HEAD）0 errors／22 warnings。

**已知差異**：切換器放在設定頁（桌面版在側邊欄）；桌面版會把閘道器整個換到目標設定檔的後端
（spawn／prewarm／色塊／改名刪除／匯入匯出／每設定檔的工作狀態點），手機版只是讓請求帶上
`?profile=` 並重載清單，周邊功能皆未移植；記住的對話桌面版按設定檔記、手機版按連線記，
所以換了設定檔之後冷啟動還原會安靜略過；**閘道器的 websocket 連線沒有設定檔概念**
（`HermesGatewaySocket` 全文沒有 profile），所以切換後進行中的即時連線不會跟著換設定檔
（手機端在切換時把目前對話收掉，那場對話屬於舊的設定檔），舊連線上尚未回來的核准／澄清
提示仍可能抵達。

**手動排序、置頂專區、從清單匯出與兩種列樣式（2026-12-12，E6／E7／E10／E12）**：桌面版的側邊欄可以拖曳對話排出自己的順序、置頂的對話住在最上方的「已釘選」專區、長按選單可以直接匯出，而且列有單行與收件匣（卡片）兩種樣式。iOS：新檔 `Features/Sessions/SessionOrdering.swift`（六種排序含手動、`SessionOrderingStore` 記住排序鍵與手動順序、`SessionManualOrder` 的對帳與組內套用）與 `Features/Sessions/SessionPinning.swift`（置頂順序與解析）；`SessionsListView.swift` 多了「已釘選」專區（可收合、可自己排序）、一般分組濾掉已置頂的列、長按選單多「匯出」、工具列多「編輯」按鈕讓清單進入搬移模式。排序選單的手動項只有在那個順序生效時才出現（filter-menu.tsx:210-215），改選其他排序即離開手動順序。手動順序只決定**組內**的序列，組別順序不變（order.ts:143-225）。「收件匣樣式」是 `SessionFilterStore` 的 `cardRows`（預設關，與桌面版 store/layout.ts:346 相同）：開著時列變成卡片（上方多一行工作區名稱），而「預覽」欄位只在卡片式列才出現（filter-menu.tsx:221-232）——面板與列都照這條規則。型別檢查 0 errors／22 warnings。**修掉的花費解碼**：閘道器寫 `actual_cost_usd`，模型寫 `actualCostUSD`，只做 camel case 會變成 `actualCostUsd` 而永遠對不上（解碼器已改成逐段判斷 `Id`／`Usd` 這兩個縮寫，見第十六處 Core 例外）。**已知差異**：桌面版用自由拖曳挑出手動順序，手機版用清單本身的編輯模式搬移；桌面版的「已釘選」區在搜尋時隱藏，手機版相同；置頂區不分頁。

**篩選與顯示面板（2026-12-12，E1／E3／E4／E5）**：桌面版的側邊欄有一個篩選選單（apps/desktop/src/app/chat/sidebar/filter-menu.tsx:256-452），iPhone 版原本只有兩條範圍 chip與固定的列欄位。iOS：新檔 `Features/Sessions/SessionFilterStore.swift`（篩選與檢視偏好，@Observable＋UserDefaults，對話清單與聊天抽屜共用）、`Features/Sessions/SessionFilterPanel.swift`（面板本體）、`Features/Sessions/SessionPullRequestBuckets.swift`（PR 分桶與閘道器呼叫）；`SessionsListView.swift` 的工具列多一顆「篩選與顯示」按鈕（篩選生效時變實心），`SessionSupport.swift` 的 `SessionRowView` 依勾選決定列上顯示的欄位。**列欄位（E3）**：六種（預覽／已更新／詞元數／花費／PR／設定檔），預設是預覽與已更新（桌面版的 `SIDEBAR_DEFAULT_ROW_META`）；花費只在真的有對話花過錢時才出現在選單裡，PR 只在閘道器讀得到 pull request 時才出現（桌面版 `rowMetaOptions`／`prAvailable` 的同一組條件）。**狀態桶（E4）**：四種（運作中／未讀／草稿／閒置，用桌面版繁中語系的用字），草稿沿用桌面版的真義——開著但還沒送出任何一輪（store/session-states.ts 的 `$draftSessionIds`）。**PR 篩選（E5）**：五種（開啟／草稿／已合併／已關閉／無 PR），分桶規則照桌面版 `pullRequestBucket`（merged→merged、closed→closed、其餘看 draft）；資料走閘道器 `/api/git/review/pr-list`（body 帶 path／branches／numbers，回應 `{"ghReady":…, "prs":[…]}`，欄位是 camelCase，共用解碼器的自訂策略原樣通過）。**其他**：專案與設定檔各是一組勾選框；「顯示所有工作階段」關掉時，依專案分組只預覽每個專案最近三場對話（桌面版 `projectTreePreviewLimit`）；「已封存」開關與範圍 chip 是同一個檢視的兩個入口；篩選把每一場對話都藏起來時，空狀態直接說明並提供重設；重設會連排序與分組一起還原（桌面版 `resetSidebarView`）。型別檢查 0 errors／22 warnings，四支探針回歸全過。**已知差異**：桌面版的「需要輸入」狀態（有一輪在等你回答）在手機端沒有可讀的依據（閘道器的對話列不帶該欄位），所以沒有這一欄；專案分組的資料夾與工作樹子節點已補上（C4，見「專案樹的資料夾與工作樹子節點」一節）。

**YOLO 與自動封存（2026-12-12，G1 全域／G6）**：桌面版的全域 YOLO 是狀態列上的閃電按鈕（Shift+點擊），底層寫的是閘道器共用設定裡的 `approvals.mode`（`lib/yolo-session.ts:41-56`、`gateway/session_tui_config.py:369-383`——二值：開＝`off`、關＝`manual`，不還原原本的模式），手機版把它放在安全性頁的「YOLO：自動核准」開關，走 `PUT /api/config`（閘道器深合併，並在 `approvals.mode` 變動時廣播 session info，`hermes_cli/web_routers/config_env.py:196-203`）；閘道器的設定記錄沒有 `approvals.mode` 時顯示 `EmptyStateView`（不會壞掉），載入用 `ProgressView`、失敗用 `InlineBanner`。**單場對話的 YOLO（2026-12-12 已補）**：`config.set` 的 `key: yolo`＋`session_id`（`lib/yolo-session.ts:16-33`）——狀態頁的會話控制多了 YOLO 開關，讀 `session.info` 的 `yolo` 欄位（照 `stored_session_id` 歸屬，三來源的 OR），寫入同一條 config.set；全域 YOLO 開啟時停用並附說明。線路未驗證：只過型別檢查、五支探針未覆蓋、實機未跑。自動封存（`sessions.auto_archive`＋`sessions.auto_archive_days`，桌面版 `app/settings/auto-archive.ts:22,47,72`、閘道器預設 `hermes_cli/config_defaults.py:2226-2230`）在工作階段頁有「自動封存」分區：開關＋週期選擇器，週期是桌面版的 1／3／7／14／30／90 天、預設 3 天，兩個鍵分兩次 sparse patch 寫入（閘道器深合併，結果等同桌面版的一次 patch）。**與桌面版的差異**：桌面版的「已封存對話」清單頁已補（設定 → 工作階段 →「已封存對話」，取消封存與永久刪除，2026-12-12）；手機版的對話清單也能切範圍看已封存對話，兩者是彼此之外的入口。

**選項漂移（2026-12-12）**：桌面版的 `ENUM_OPTIONS`（`app/settings/constants.ts:233-256`）優先於後端 schema 的選項（`app/settings/config-field.tsx:146` 的 `enumOptions ?? schema.options`），手機端有兩處沒跟到：「對話模式」該是 `chained`／`gpt-live`（原本列的是後端從來沒有的舊模式），「情境引擎」該含 `compressor`（內建的壓縮摘要器，也是 `hermes_cli/config_defaults.py:1248` 的實際預設；後端 schema 只給 `default`／`custom`，`hermes_cli/web_server_config.py:146`）。兩處都改成桌面版的清單，並在選擇器上明確傳 `options:`。

**專案樹的資料夾與工作樹子節點（2026-12-12，C4）**：桌面版在「依專案」分組時把每個專案展開成樹——專案下面是資料夾（儲存庫），資料夾下面是分支軌道與工作樹，軌道裡是那條軌道的對話（apps/desktop/src/app/chat/sidebar/projects/workspace-groups.ts:50-100）。結構由閘道器建構（`tui_gateway/project_tree.py::build_tree`），手機版讀同一棵樹：新檔 `Features/Sessions/ProjectTree.swift`（`SessionProjectTreeStore` 讀 `GET /api/profiles/projects/tree`、`ProjectTreeSnapshot` 帶著閘道器的歸位規則、`ProjectTreeBuilder` 合併工作樹與軌道）與 `Features/Sessions/ProjectTreeView.swift`（資料夾與軌道的畫面）；`SessionGroupModes.swift` 的專案分組改由樹決定歸位（閘道器的擁有者名單先贏，其次專案記錄的成員，最後是對話自己路徑所在的資料夾，workspace-groups.ts:433-520）；對話清單的專案分組下面畫出這棵樹（對話列仍是手機版自己的列，帶未讀點、meta 欄位與滑動動作），長按軌道有「在此資料夾開新對話」「切換分支」「移除工作樹」，工作樹異動後重讀樹。狀態分組的「working」改用桌面版繁中語系的「運作中」（i18n/zh-hant_chrome.ts 的 sidebar.filter.working）——app 其他地方的「執行中」指執行中的行程，兩者刻意不同。**已知差異**：桌面版用 websocket 即時推播專案樹的變更，iPhone 版走 REST，樹要重載才更新；軌道動作沿用既有的工作樹表單，而那些表單吃 `HermesProject`，閘道器自動發現、不在專案清單裡的資料夾因此開不了表單；預覽上限照桌面版的 `projectTreePreviewLimit`（3 或 2000）。型別檢查 0 errors／22 warnings。**驗證**：閘道器這條路的線路形狀已對過——`scripts/probe-project-tree.py` 十一項全過（鍵名拼寫、空資料夾仍在樹上、封存的專案與對話不在樹上、沒人認領的對話自成一個自動專案），最後一步把擷取的負載交給 App 自己的模型（`HermesModels.swift` ＋ `ProjectTreeModels.swift`，主機端 swiftc 編譯）真的解一次，確認對話數、花費、詞元數、最後活動時間與軌道編號都讀得到；為此 `ProjectTree.swift` 拆成模型（`ProjectTreeModels.swift`）與畫面／store（`ProjectTree.swift`）兩檔，Xcode 專案用的是檔案系統同步群組，新檔自動收編，專案檔不用動。

**拖曳移動到專案（2026-12-12，C5）**：桌面版可以把一場對話拖到側邊欄的專案列上，拖放只是「移到專案」這個動作的捷徑（apps/desktop/src/app/chat/session-drag.ts:272,391——放開後呼叫的正是列上「移到專案」選單同一個 `moveSessionToProject`），而那個動作是兩次寫入：工作目錄跟著專案根資料夾走（`session.workspace.move`），再把歸屬寫到對話上（`session.mutate` 的 `project_membership`）。iPhone 版：對話列右邊多一顆拖曳把手，把手拖到目標專案的標頭或它下面的資料夾區塊，就會寫入同一組兩次變更，接著重讀專案樹（對話換了歸屬，樹也跟著換位置）。**已知差異**：桌面版整列都可以拖（它的側邊欄一直有專案列在那裡等著），手機端的列還得顧長按選單（重新命名、標為已讀、移到專案⋯⋯），整列拖曳會跟長按搶手勢，所以拖曳收在把手那一格，把手只帶對話的 id、由專案標頭那邊寫入；把手只在「依專案」分組出現，因為那是唯一有專案列可放的分組。閘道器自動發現、還沒存成專案的資料夾不能當目標（沒有可以寫入的專案歸屬）。型別檢查 0 errors／22 warnings；拖放本身是畫面互動，沙箱裡沒有實機可跑，寫入那兩步則由 `scripts/probe-projects.py` 驗過（工作目錄移動與歸屬寫入）。

**轉錄內頁內搜尋（2026-12-12，G3）**：桌面版的 ⌘F 搜的是正在讀的那個對話畫面，不是 App 同時掛著的每一場對話（apps/desktop/src/lib/find-in-page-scope.ts）。手機版：聊天頁的工具列多一顆「在對話裡搜尋」，點開是畫面頂端的搜尋列（輸入框＋「n/m」計數＋上一個／下一個）；命中的訊息會被框起來（目前站的那一個框得比較深），按下一個會捲到那一則。搜尋範圍是**正在讀的這場對話**：手機端的轉錄是一個視窗，較早的訊息要分頁載入，所以搜尋先把剩下的分頁載進來再算命中（桌面版的轉錄本來就整份在畫面上；手機端最多載 50 頁，超長的對話只搜尋前 50 頁）。命中的是訊息文字（`turn.text`），思考區與工具列不列入。型別檢查 0 errors／22 warnings。

**新對話逐次指定模型與工作目錄（2026-12-12，E8）**：桌面版的新對話在送出第一句話之前就可以挑這場對話要用的模型與資料夾（側邊欄的簡化入口 `nav-items.tsx:19-24`、`simplified-new-session.tsx:165`；送出時 `session.create` 帶著它們，`session-create-request.ts:180-197`）。iOS：新檔 `Features/Chat/NewSessionOptions.swift`（模型表單＋工作目錄表單，空／讀取中／失敗三態齊備），入口接在輸入框的「新對話」、對話抽屜的「新對話」與對話清單選單的「新對話」；`HermesStore` 新增 `pendingWorkingDirectory` 與 `startNewSession(model:workingDirectory:)`，工作目錄以 `cwd`＋`cwd_explicit` 隨 `session.create` 送出（`gateway/session_policy.py:458-460`），模型以該場對話自己的 override 送出（`session-create-request.ts:135-139`：只有手動挑選才會 ride，預設來源的模型不得釘住新對話），兩者都不改設定檔的預設；閘道器拒絕該目錄時只重試一次，且不清掉記住的預設（逐場挑選不污染全域）。**已知差異**：桌面版的簡化入口還能挑「連線＋設定檔」，手機版的 profile 是全域開關（`HermesClient.setProfile` 走 `?profile=`），閘道器把 `session.create` 的 profile 視為連線隱含（`gateway/session_controls.py:115`）、websocket 連線也不帶 profile，做不出「只影響這一場」；桌面版會把挑選持久化成 app-global workspace（`store/session.ts:1887-1888`），手機端刻意只影響這一場；選資料夾用閘道器的檔案系統瀏覽（桌面版是主機原生資料夾對話框）；`reasoning_effort`／`fast`／`service_tier` 這三個 desktop create 會帶的欄位手機端沒做（沒有對應的逐場控制）。
