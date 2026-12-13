# Hermes iOS — 實作契約（所有實作 agent 必讀）

移植來源：`NousResearch/hermes-agent` 的 `apps/desktop`（Electron + React）。
本文件定義**所有 agent 共用的介面**。任何 agent 不得修改本文件以外的共用檔案。

---

## 0. 硬性規則

1. **Swift 5.9+ / SwiftUI / iOS 17.0+**。不引入任何第三方相依（無 Swift Package）。
2. **不改動** `HermesIOS/DesignSystem/`、`HermesIOS/Core/`、`HermesIOS/App/` 底下的既有檔案。
   需要新能力時，在**自己擁有的資料夾**內用 `extension` 擴充。
   **例外（2026-12-07，兩處）**：`Core/Networking/HermesClient.swift` 的 `mutateSession`／`deleteSession`
   改成先讀 mutation snapshot、帶著身分寫入；`Core/State/HermesStore.swift` 的對話清單加上範圍與排序。
   **例外（2026-12-10，第三處）**：`Core/Models/HermesChat.swift` 的 `HermesTurn` 加上 `rowID`（閘道器的
   durable `messages.id`，整數）。訊息層的編輯重送與從訊息分支要按這個數字定位（`truncate_before_row_id`、
   `through_message_id`），用本機 UUID 會截錯列；不改的話訊息層操作會靜默失敗。
   **例外（2026-12-10，第四處）**：`Core/State/HermesStore.swift` 加入訊息層操作（`editTurn`／`regenerateTurn`／
   `branchFromTurn`）、durable rowID 重綁（`rebindDurableRowIDs`）與 slash 本地分派（見規則 9、10）。
   **例外（2026-12-10，第五處）**：`Core/Storage/AppSettings.swift` 加入 `reactionsEnabled`（桌面版的訊息
   反應開關，預設關、外觀頁持有 — store/reactions-enabled.ts）；`Core/Networking/HermesGatewaySocket.swift`
   的 `mapEvent` 加入 `message.reaction` 事件解析（代理的即時反應，contracts/events.py:783）。兩者沒有
   extension 點：開關要隨其他偏好持久化，事件映射是 Core 內的封閉 switch。
   **例外（2026-12-11，第六處）**：`Core/State/HermesStore.swift` 加入模型切換狀態（F4：
   `selectedModelProvider`／`modelPickStash`／`modelPickerOpenRequest`／`modelSwitchConfirm`、
   `switchModel`／`confirmModelSwitch`，見規則 14）與卡住對話的閂（A7：`resumeExhaustedSessionID`／
   `retryResume`、`openSession` 的 3 次重試）。模型切換的 wire 由 store 持有、畫面只讀它；resume 的
   重試與閂要放在看得到開場失敗的那一層（桌面版 `$resumeExhaustedSessionId` 同樣在 core），而
   `openSession` 本來就在 store 裡——沒有 extension 點。
   **例外（2026-12-11，第七處）**：B2／B5／B8 觸及三個 Core 檔：
   `Core/Storage/AppSettings.swift` 加入 `showReasoning`（第五處的同類偏好）；
   `Core/Models/HermesChat.swift` 的 `HermesTurn` 加入 `isContentRefused`／
   `contentRefusedNotice`（B8）與 `reasoningDuration`（B2 的量測結果）；
   `Core/State/HermesStore.swift` 加入推理計時（`reasoningBegunAt`／`reasoningEndedAt`）與
   `dismissedToolRows`（B5）。三處都是**既有結構缺欄位**：被拒與耗時要隨列解析、計時與
   隱藏狀態要跨畫面共享，沒有 extension 點。
   **例外（2026-12-11，第八處）**：A5 觸及 `Core/Storage/AppSettings.swift`：
   加入 `showTimelineRail`（桌面版 `hideThreadTimeline` 的 show 形式，預設開＝桌面版預設
   false；外觀頁持有，gate 時間軸軌的顯示與轉錄右內距——桌面版 store/thread-timeline.ts
   與外觀設定「隱藏對話時間軸列」是同一個偏好）。偏好要隨其他設定持久化，沒有 extension 點。
   **例外（2026-12-11，第九處）**：D6 觸及 `Core/State/HermesStore.swift` 與新增的
   `Core/Storage/SessionWorkspace.swift`：建立工作階段時帶上使用者設定的預設工作目錄
   （`session.create` 的 `cwd`＋`cwd_explicit`，桌面版 session-create-request.ts 的同一組
   欄位），並在閘道器因該目錄拒絕時清掉記憶、不帶 cwd 重試一次——閘道器的 cwd 必須是存在的
   絕對路徑（gateway/session_policy.py），資料夾被刪掉時新對話會全部開不起來。桌面版把這個
   目錄記在主機端（Electron bridge），手機沒有主機檔案系統，改記在本機並按連線分開。
   `session.create` 的參數在 `HermesStore.attach` 裡組出來，沒有 extension 點。
   兩處都是**修正既有功能在現行閘道器上不能用**，不是新增能力：閘道器對缺 `request_id` ＋
   `expected_revision` 的 session 寫入一律回 409（`mutation_identity_required`，
   `hermes_cli/web_server_sessions.py`），不改的話改名、釘選、封存、標為已讀與刪除全部失敗；
   跨設定檔的對話清單則需要統一清單端點（`/api/profiles/sessions`），而清單本身住在 `HermesStore`。
   **例外（2026-12-11，第十處）**：F1／F2／F3 觸及 `Core/State/HermesStore.swift`：加入佇列鏡像
   `queuedPrompts`、三個 slash 實作 `steerTurn`／`steerRunningTurn`／`queueTurn`／`queuePrompt`／
   `showUsageReport`／`runtimeIDForSessionCall`（見規則 15）、`runSlash` 的三個 case、`finishTurn`
   對鏡像頭一筆的移出，以及 `slashHelp` 的文案。slash 分派、排隊訊息的線路狀態與回合結束的
   掛鉤都住在 store，沒有 extension 點。
   **例外（2026-12-11，第十一處）**：C9 觸及 `Core/State/HermesStore.swift` 的 `finishTurn`：
   回合結束時先以 `setUnread` 保持目前對話的讀取水位為最新（桌面版在工作階段保持選取時
   持續更新水位），再重載清單——閘道器的未讀旗標由水位推導（persistence sqlite
   `session_unread`：活動晚於 `last_read_at` 即未讀；NULL＝從未記錄＝已讀，0＝未讀；
   訊息路徑不寫旗標），手機沒有跨對話的 busy→idle 狀態，以刷新時機替代桌面版的暫態邊。
   水位保持與重載都只能在 `finishTurn` 裡發生，沒有 extension 點。
   **例外（2026-12-11，第十二處）**：C3 觸及 `Core/State/HermesStore.swift`：加入專案清單
   `projects`／`projectsUnavailable`、`loadProjects`（`projects.list`）、`moveToProject`、
   `detachFromProject` 與 `applyMembership`。專案清單與移動寫入都住在 store（對話列自帶的
   `SessionInfo.projectID` 也在模型裡），沒有 extension 點。
   **例外（2026-12-12，第十三處）**：D5 與 C6 觸及 `Core/Storage/AppSettings.swift` 與
   `Core/State/HermesStore.swift`：`AppSettings` 加入通知的三組本機偏好（啟用與種類、
   靜音、完成提示音），偏好要隨其他設定持久化，而 `AppSettings` 是共用檔、沒有 extension
   點；`HermesStore` 加入通知派送的呼叫點（回合完成／失敗、核准、澄清）、通知按鈕的核准
   回覆（`answerApprovalFromNotification`），以及工作樹建立後在該目錄開新對話的掛鉤
   （`startNewSession(inWorkingDirectory:)`：記住工作目錄，下一次 `session.create` 以
   `cwd`＋`cwd_explicit` 帶上，D6 的 `Core/Storage/SessionWorkspace` 機制）。socket 的事件
   映射是 Core 內的封閉 switch 且不得修改，所以派送點只能落在 store；工作目錄機制同樣
   沒有 extension 點。
   **例外（2026-12-12，第十四處）**：E9／E11 觸及 `Core/State/HermesStore.swift`
   （`setActiveProfile(_:)`、`rememberedSessionID`／`rememberCurrentSession()`／
   `restoreLastSessionIfEnabled()`、連線換主機時重設）與 `Core/Networking/HermesClient.swift`、
   新檔 `Core/Auth/HermesProfile.swift`：設定檔是全域開關，但 Features 底下 30 多個畫面
   各自建立 `HermesClient`，只改 store 自己那一個會讓其餘畫面繼續讀舊的設定檔。照認證權杖
   的做法（`HermesCredential`），profile 改成共用槽位：`HermesClient.setProfile` 同時寫進
   共用槽位、`perform` 每次請求先讀共用槽位。這兩處都是 Core 內的封閉狀態，沒有 extension
   點。
   **例外（2026-12-12，第十五處）**：E1 批次觸及 `Core/Networking/HermesClient.swift` 的
   `postRaw`：音訊端點（`/api/audio/transcribe`、`/api/audio/speak`）自己組 `URLRequest`、
   不經 `perform`，所以讀不到第十四處加上的共用 profile 槽位——切換設定檔之後，音訊仍讀舊
   設定檔的設定。閘道器的音訊路由收 `profile: Optional[str]`
   （`hermes_cli/web_routers/audio.py`），桌面版對 REST 一律帶 `?profile=`
   （`apps/desktop/src/api/sessions.ts`），手機版要一致就得讓 `postRaw` 也讀
   `HermesProfile.shared`。`postRaw` 把 URL 的組法寫死在方法本體裡，extension 無法改寫
   方法本體，沒有 extension 點。
   **例外（2026-12-12，第十六處）**：E1 批次觸及 `Core/Models/HermesModels.swift` 的
   `HermesCoding.propertyKey`：閘道器寫 `actual_cost_usd`，模型寫 `actualCostUSD`，
   而轉換只做 camel case 時會得到 `actualCostUsd`——對不上就是永遠解不出來，花費欄位
   永遠是 0，列上的花費與篩選面板的「費用」也就不會出現。改成逐段判斷這個 app 自己用大寫
   拼的縮寫（`Id`→`ID`、`Usd`→`USD`；`logoUrl`、`hasApiKey`、`skillMd` 那些維持 camel
   case）。這個轉換是 Core 內的封閉函式，沒有 extension 點。
   **例外（2026-12-12，第十七處）**：C9 觸及 `App/RootView.swift`：加入 `scenePhase` 的
   前景與背景切換（背景完成未讀點的判定點）。桌面版的未讀點亮在 busy→idle 的即時邊沿
   （apps/desktop/src/store/session-states.ts:806-830），手機沒有跨對話的即時狀態，
   改成「離開前景時記住正在跑的對話，回到前景時重讀清單、比較閒置」。前景與背景的
   切換只有場景生命週期知道，而 `RootView` 就是 App 根視圖（`HermesIOSApp` 掛的就是它），
   沒有 extension 點。標記本身、判定規則與未讀點都在
   `Features/Sessions/SessionFinishedUnread.swift`（自己的資料夾），`Core/` 不動。
   **例外（2026-12-12，第十八處）**：G1 觸及 `Core/Models/HermesChat.swift`、
   `Core/Networking/HermesGatewaySocket.swift`、`Core/State/HermesStore.swift`：單場對話的
   YOLO 開關要讀寫閘道器的單場核准繞過。桌面版從 `session.info` 事件的 `yolo` 欄位讀
   （全域 approvals.mode、行程 env、單場旗標三者的 OR；tui_gateway/server.py:1455-1463），
   寫入用 `config.set` key `yolo` ＋ `session_id`（methods_config_set.py:347）。手機版把
   `sessionInfo` 事件擴充帶上 `yolo`／`approval_mode`／`stored_session_id`，store 加
   `sessionYolo`／`sessionApprovalMode` 狀態與 `setSessionYolo` 寫入方法。事件枚舉、事件解析
   與對話狀態都在 Core，沒有 extension 點。開關 UI 在 `Features/Chat/SessionStatusSheet.swift`
   （自己的資料夾）。
   **例外（2026-12-13，第十九處）**：模型真實顯示／思考程度／外掛清單批次觸及
   `Core/Models/HermesChat.swift`、`Core/Networking/HermesGatewaySocket.swift`、
   `Core/State/HermesStore.swift`：閘道器的 `session.info` 事件本來就回報
   `model`／`provider`／`reasoning_effort`／`reasoning_effort_wire`
   （tui_gateway/server.py::_session_info），手機端的事件解析只取了 yolo 等欄位，
   工具列因此只能顯示設定檔預設、而不是對話實際運行的模型。解析補齊四個欄位；store
   加入各對話的實際模型與推理狀態（`sessionLiveModels`／`sessionLiveReasoning`，開啟
   對話時先從清單欄位播種）、`setSessionReasoning`（WS `config.set` key `reasoning`，
   與桌面版 composer 的 reasoning pill 同一條線，methods_config_set.py::_set_reasoning）
   與 `loadPluginRows`（WS `plugins.list` — HTTP 的 desktop-plugins 路由只在 webapp
   surface 提供，手機連閘道器接聽號時是 404）。事件枚舉、事件解析與對話狀態都在
   Core，沒有 extension 點。思考程度與外掛的畫面在 Features（自己的資料夾）。
3. 每個 agent 只寫自己擁有的資料夾（見 §5）。兩個 agent 不得寫同一個檔案。
4. UI 文案一律**繁體中文**字面量，直接寫在 Swift 原始碼裡（不建 strings catalog）。
5. 註解只寫「為什麼」，不寫「做什麼」。不要留 TODO。
6. 每個畫面必須處理**空狀態、載入中、錯誤**三種狀態（用 `EmptyStateView` / `ProgressView` / `InlineBanner`）。
7. 設計語言必須沿用 Hermes Portal 的視覺（見 `docs/inventory/`），但**版面與互動要符合 iOS 直覺**：
   底部 Tab、導覽列右上的 `+`、左滑動作、長按選單、sheet 取代桌面彈出視窗。
8. 每個 `View` 都要能在 iPhone 與 iPad 上正常運作（`NavigationStack` + `.navigationTitle`）。
9. **session 的兩種 id 與 slash 寫入的圍欄**（2026-12-07）。閘道器對同一個對話有兩個 id：stored key（HermesStore.currentSessionID；REST 端點與 session.resume 的位址）與 runtime id（runtimeSessionID；每個 session-scoped RPC 的位址），兩者永不相同、帶錯回 4001。所以 REST 讀取與 session.resume 用 stored key，session-scoped 寫入（session.mutate）用 runtime id；runtime id 要從 session.resume 的回應取，因為剛開啟、還沒跑過一輪的對話 runtimeSessionID 仍是 nil。session.mutate 是帶身分的圍欄寫入：rename 是唯一免 expected_generation 的操作（閘道器 _METADATA），其餘（rewind／branch／compress／model）一律要，缺 request_id＋expected_revision 回 409。輸入框的 slash 指令（/stop /new /title /undo /retry /compress /branch /model /help）由 HermesStore.runSlash 本地分派，對齊閘道器 gateway_chat_commands.py 的 VIEW_ROUTES；其餘指令（技能、目標）不在表內，送出後由閘道器或模型處理；`/steer`、`/queue` 與 `/usage` 於 2026-12-11 加入本地表（見規則 15）。
10. **訊息層操作的定位與 durable rowID**（2026-12-10）。編輯重送、重生成與從訊息分支都走圍欄 `session.mutate`：
    編輯與重生成是 `rewind`（payload `target_message_id`）＋普通 `prompt.submit` 重送，對應桌面版
    `splitRewindSubmit`（canonical-protocol.ts）；從訊息分支是 `branch`（payload `through_message_id`），
    子對話代號從收據的 `branched_session_id` 取。rewind 目標必須是**使用者列**：閘道器 `_user_turns`
    （gateway_chat_commands.py）只認有 `row_id` 的活使用者列，所以點到助理列時映射到緊鄰的前一則使用者列
    （`userTurnAimingAt`），該列沒有 durable id 就拒絕、不往更舊的列找（桌面版 planReload 也不猜切割）。
    切割會封存後面的使用者回合（deep cut）時先顯示確認框，文案沿用桌面版（i18n zh.ts 的
    restoreTitle／restoreBody／restoreConfirm）。樂觀回合只有本機 UUID，回合結算後由 `rebindDurableRowIDs`
    比對轉錄內容學回閘道器給的列號（對應桌面版 resolveDurableRowId／applySurvivorRowIds）；比對不到就留 nil，
    選單入口自然關閉，不會對猜到的列下刀。
11. **訊息反應（iMessage 風格 tapback）**（2026-12-10）。長按選單的「加入回應」開快捷選擇器（桌面版
    QUICK_REACTIONS 六枚：❤️👍👎😂‼️❓；完整 emoji 庫需自帶資料，未移植 — 已知差異）。寫入是 session-scoped
    RPC `message.react`（runtime id；參數 `row_id` 或 `newest_role`、`emoji`（null 清除）、`author`="user"），
    tapback 語意由閘道器決定：每作者一枚、同表情再點收回、不同表情替換。樂觀回合用 `newest_role`（閘道器
    解析該角色最新列）。開關在外觀設定（預設關，`AppSettings.reactionsEnabled`）；開關只擋選擇器入口，
    已存反應永遠顯示（store/reactions-enabled.ts 明說關閉只擋 UI）。代理的反應經 `message.reaction` 事件
    （row_id＋完整清單）即時上色；`HermesTurn.reactions` 從列的 `display_metadata.reactions` 解析。
12. **會話清單操作的寫入鍵**（2026-12-10）。已讀狀態是 `PATCH /api/sessions/{id}` 的 `unread`
    鍵（閘道器 sessions.set_read 的水位標記；桌面版 session-unread-remote.ts 同一金鑰），與
    改名／釘選／封存／刪除走同一條帶身分的 mutateSession。分支任意對話：對目標的 stored key
    做 session.resume 取圍欄與 runtime id，再 session.mutate `branch`（空 payload），子對話
    代號從收據的 branched_session_id 取。封存動作是共用語意：該列已封存時同一個動作轉為
    還原（桌面版 session-actions-menu.tsx #98813）；手機版以清單範圍（已封存）判斷。開啟
    對話自動標為已讀（best-effort，桌面版清整個會話家族、手機版清該列）。unread 寫入帶
    10 秒 write guard（桌面版 session-unread-remote.ts UNREAD_WRITE_GUARD_MS）：進行中的
    列表頁在 PATCH 之後落地時，guard 讓剛寫入的值壓過舊頁（`applyUnreadGuard`），寫入
    失敗則撤掉 guard。
13. **轉錄向後分頁（「顯示更早」）**（2026-12-11）。分頁狀態在轉錄回應的
    `pagination.has_more`／`next_cursor`（latest 式讀取才回報；真閘道
    `web_routers/sessions.py get_session_messages`＋`transcript_paging.py` 向後分頁）。
    取下一頁用 `before_cursor`，且**不帶 offset、不帶 order=oldest**（真閘道
    `_parse_before_cursor` 對兩者直接回 400；桌面版包裝 `api/sessions.ts` 同樣不送）。
    游標讀取回更早的一頁（時序）與新的 `has_more`／`next_cursor`；`refreshTranscript`
    換掉視窗時必須同步重讀分頁狀態（編輯／重生成會經過它），`startNewSession` 清空。
    UI：轉錄頂部「顯示更早的訊息」邊緣按鈕（文案＝i18n zh.ts showEarlier 轉繁體）；
    滾動錨點在按鈕動作內完成（記下讀者所在列 → 載入 → 僅在前置成功時 scrollTo 該列），
    不用殘留的 @State。桌面版的兩段式（先展開已 materialize 的 DOM 視窗、再抓取）與其
    showNewer 同屬虛擬化渲染產物；手機版一次渲染所載全部，只做抓取段。
14. **模型切換雙通道**（2026-12-11）。聊天頁的模型選擇器（ModelPickerSheet；頂部模型入口
    與裸 `/model` 都會開啟）走 WS `config.set`：key=model、value=`"<model> --provider
    <provider>"`、scope 空＝session（持久性由閘道器決定），對齊桌面版 ChatSurface 的 wire。
    無 live session→4001；忙碌且未確認→deferred（下一回合開始生效）；EXPENSIVE_MODELS
    （claude-opus-5／gpt-6）未確認→confirm_required，帶 confirm_expensive_model=true 才落地。
    無 session 的 pick 存 `modelPickStash`，由 `session.create` 的 `model`／`provider` 帶入
    （閘道器的 create override 語意）。設定頁的全域指派走 REST `POST /api/model/set`
    （profile-wide）：scope 必填——缺 scope／provider／model 鍵→422（先判 `"scope" not in
    body`，否則空字串會誤回 400）、scope 值非法→400；scope=main 改主模型；scope=auxiliary
    空 task 重指派所有既有槽、有名 task 只改該槽，只寫 provider／model、main 不受影響
    （web_models.py:136-154、web_routers/models.py:401-452）。**未移植（已知差異）**：
    `--once`／`--reasoning`／`--global` flag、MoA／secondary 的 `--session` scope、
    `session.info` 事件的 model 重解析。
15. **/steer、/queue 與 /usage 的線路**（2026-12-11）。`/steer <提示>` 導正進行中的回合：
    `session.steer`（gateway/session_busy_controls.py:193-234）用 **runtime id**，參數是
    `session_id`／`text`／`execution_generation` 的精確集合——generation 必須是整數
    （`type(...) is not int` 回 4001），桌面版的協定層同樣注入它
    （canonical-protocol.ts:425-431）。`status=="queued"` 是接受（文字已 latch），`rejected`
    是回合先結束。接受顯官方 zh-hant 的 steerQueued；沒有進行中回合或遭拒→改走排入路徑，
    顯 steerNoActiveTurn／steerRejected（zh-hant_session_commands.ts；桌面版
    slash-session-commands.ts 的 steer 分支）。`/queue <提示>` 進 owner 的持久 FIFO：
    `prompt.submit` 帶 `queued: true`（hermes_cli/gateway_queue.py:1-13——Ink 與 Desktop 排入
    忙碌輸入的同一路徑；owner 在 accept 時提交，目前在回合之後依 FIFO 跑一次）。回應是
    admission 收據，**成功以 `admission_id` 為準、不看 status**——忙碌時排入的收據讀
    `queued`，閒置時 admitted 的會被 drain 立即取走而讀 `started`
    （session_contract.py:53-60；經典 CLI 的 submit_queued 讀同一個鍵）。手機只保留鏡像
    `queuedPrompts` 供計數（裸 `/queue` 顯「N 則排隊訊息」），回合結束時鏡像移出頭一筆。
    `/usage` 走 `slash.exec`（command "usage"；回應是 `{"type": "exec", "output": …}`，
    gateway/session_commands.py:481），原樣顯示 `output`。session-scoped 呼叫
    （`prompt.submit`、`slash.exec`）一律用 runtime id（`runtimeIDForSessionCall`，必要時
    resume）。提示文字以 50 字截斷加「…」（桌面版 PREVIEW_CHARS）。

---

## 1. 設計系統 API（`HermesIOS/DesignSystem/`）

### 配色 `Palette`
```swift
Palette.canvas            // 畫布底色
Palette.stage             // 主要面板
Palette.sidebar           // 側欄 / 清單底
Palette.elevated          // 浮動卡片（永遠不透明）
Palette.sunken            // 下凹區（程式碼區塊）
Palette.separator         // 1px 分隔線
Palette.separatorStrong
Palette.textPrimary / textSecondary / textTertiary / textQuaternary
Palette.badgeGreen / badgeGreenTint / badgeRed / badgeRedTint
Palette.badgeAmber / badgeAmberTint
Palette.live / warning / danger / dangerBright
```

### 原色 `Primitive`（品牌色，勿改）
```swift
Primitive.blue       // #0000F2  品牌主藍
Primitive.violet     // #6D28D9
Primitive.pink       // #B0124F
Primitive.red        // #C40D0D
Primitive.orangeDeep // #A33F00
Primitive.yellow     // #F2F200
Primitive.green      // #00F279
Primitive.cyan       // #00F2F2
Primitive.navy       // #0B0B24
Primitive.white      // #F2F2F2
```

### 強調色 `AccentOption`
```swift
AccentOption.all            // 8 個：blue/violet/pink/red/orange/yellow/green/cyan
option.fill                 // 填色
option.onFill               // 填色上的文字
option.inkLight / inkDark   // 淺色 / 深色底上的品牌文字
```

### 尺寸 `Metrics`
```swift
Metrics.space2/3/4/5/6/8/10   // 8/12/16/20/24/32/40
Metrics.touchTarget           // 44
Metrics.frameInset            // 20
Metrics.radiusChip(2) radiusControl(3) radiusCard(4) radiusSurface(6)
Metrics.radiusFloating(8) radiusPanel(9) radiusTile(12) radiusFrame(15) radiusRound
Metrics.hairline              // 1
Metrics.disabledOpacity       // 0.4
```

### 字體 `Typo`
```swift
Typo.displayXL(34) displayLG(26) displaySM(20)   // Oswald
Typo.section(15) body(15) callout(14) ui(15)   // Mona Sans
Typo.meta(13) subhead(13) micro(12) caption(12) chip(12)
Typo.field(16)                                     // 輸入框，永遠 >= 16
Typo.mono(13) monoSmall(11) monoTitle(13)          // JetBrains Mono
```

### 可重用元件
```swift
SurfaceCard { ... }              // elevated=true/false, padding, radius
BrandMark(size:compact:)        // Hermes 字標
PrimaryButton(title:systemImage:accent:isLoading:isEnabled:action:)
SecondaryButton(title:systemImage:role:.neutral/.destructive, action:)
IconTile(systemImage:colors:size:)
TagPill(text:systemImage:tint:)
StatusChip(text:kind:)           // .defaultChip .running .empty .warning .danger
FilterChip(title:isSelected:accent:action:)
SectionHeader(title:subtitle:trailing:) / SectionHeader(title:subtitle:)
SettingsRow(systemImage:title:subtitle:tint:trailing:)
KeyValueRow(key:value:mono:tint:)
InitialsAvatar(name:size:seed:)
StatusDot(color:isPulsing:)
EmptyStateView(systemImage:title:message:actionTitle:action:)
ProgressRing(progress:lineWidth:tint:label:)
PulseBars(tint:)
SearchField(text:$text, placeholder:)
InlineBanner(kind:.info/.warning/.error/.success, title:message:)
CodeBlock(code:language:)
AmbientCanvas(accent:intensity:)   // 螢幕底層的光暈
```

### View 修飾
```swift
.someView.screenTitle(Typo.displayLG)
.someView.sectionLabel()
.someView.monoStyle()
```

---

## 2. 狀態層（`HermesIOS/Core/State/HermesStore.swift`）

```swift
@Environment(HermesStore.self) private var store
@Environment(AppSettings.self) private var settings
@Environment(AppRouter.self) private var router
```

### 連線
```swift
store.connection          // .unconfigured / .connecting / .connected / .failed(String)
store.serverStatus        // StatusResponse?  version, gatewayRunning, activeSessions...
store.lanAddress          // String?  gateway 在區網的位址
store.lastError           // String?
store.clearError()
```

### 資料
```swift
store.sessions            // [SessionInfo]
store.turns               // [HermesTurn]  目前對話的訊息
store.skills              // [SkillInfo]
store.toolsets            // [ToolsetInfo]
store.mcpServers          // [McpServerSummary]
store.profiles            // [ProfileInfo]   （= Agents）
store.cronJobs            // [CronJob]       （= Routines）
store.messagingPlatforms  // [MessagingPlatformInfo]
store.webhooks            // WebhooksResponse?
store.modelInfo           // ModelInfoResponse?
store.modelProviders      // [ModelOptionProvider]
store.config              // HermesConfig?
store.curator             // CuratorStatus?
store.memory              // MemoryStatus?
store.usage               // HermesUsage (inputTokens/outputTokens/costUSD)
```

### 動作
```swift
await store.configure(with: settings)
await store.loadAll()
await store.loadSessions()
await store.loadCapabilities()
await store.loadModelInfo()
await store.loadProfiles()
await store.loadRoutines()
await store.loadMessaging()
await store.loadConfig()
await store.openSession(session)
await store.deleteSession(session)
await store.setPinned(session, pinned:)
await store.setArchived(session, archived:)
await store.search(query) -> [SessionSearchResult]
await store.send(text)
store.cancelStreaming()
await store.setSkillEnabled(skill, enabled:)
await store.setToolsetEnabled(toolset, enabled:)
await store.setMcpServerEnabled(server, enabled:)
```

### 對話狀態
```swift
store.currentSessionID    // String?
store.isStreaming         // Bool
store.activeToolCalls     // [HermesToolCall]
store.pendingReasoning    // String
store.selectedModelID     // String?
store.draft               // String
```

---

## 3. 網路層（`HermesIOS/Core/Networking/HermesClient.swift`）

`actor HermesClient`，已實作的方法（可直接呼叫）：

```swift
// 狀態
await client.status() -> StatusResponse
await client.webAccessStatus() -> WebAccessStatus
// 對話
await client.sessions(limit:offset:minMessages:archived:order:) -> PaginatedSessions
await client.sidebarSessions(recentsProfile:recentsLimit:cronLimit:messagingLimit:) -> SidebarSessionsResponse
await client.session(id:) -> SessionInfo
await client.sessionMessages(id:limit:offset:order:) -> SessionMessagesResponse
await client.searchSessions(query:) -> [SessionSearchResult]
await client.mutateSession(id:body:)        // body: [String: HermesValue]
await client.deleteSession(id:)
// 模型
await client.modelInfo() -> ModelInfoResponse
await client.modelOptions() -> ModelOptionsResult
await client.setModel(provider:model:)
// 能力
await client.skills() -> [SkillInfo]
await client.skillContent(name:) -> String
await client.setSkillEnabled(name:enabled:)
await client.toolsets() -> [ToolsetInfo]
await client.setToolsetEnabled(name:enabled:)
await client.mcpServers() -> [McpServerSummary]
await client.setMcpServerEnabled(name:enabled:)
// Agents
await client.profiles() -> [ProfileInfo]
await client.profileSoul(name:) -> String
await client.updateProfileSoul(name:content:)
// Routines
await client.cronJobs() -> [CronJob]
await client.cronRuns(jobID:limit:) -> [SessionInfo]
await client.cronAction(jobID:action:) -> CronJob   // action: pause/resume/trigger/cancel
// 訊息平台 / Webhooks
await client.messagingPlatforms() -> [MessagingPlatformInfo]
await client.webhooks() -> WebhooksResponse
// 設定
await client.config() -> HermesConfig
await client.saveConfig([String: HermesValue])
await client.envVars() -> [String: EnvVarInfo]
await client.setEnvVar(key:value:)
// 系統
await client.memoryStatus() -> MemoryStatus
await client.curatorStatus() -> CuratorStatus
await client.logs(lines:level:) -> LogsResponse
await client.starmapGraph() -> StarmapGraph
// 語音
await client.transcribe(audio:mimeType:) -> String
await client.speak(text:) -> (data: Data, mimeType: String)
```

**新增端點**時，在自己資料夾內寫 `extension HermesClient { ... }`（actor 可跨檔擴充）。
JSON 編解碼一律用 `HermesCoding.decoder` / `HermesCoding.encoder`（支援 snake_case、寬鬆日期）。

### 尚未實作的端點（需要的話自己加 extension）

以桌面版的 `api-surface.json`（148 個端點樣板）對照，目前覆蓋 120 個（81.1%）。
仍未覆蓋的只剩這些：

- **手機不適用（23 個）**：`/api/local-models/*`（18 個，桌面版的 llama.cpp 本地模型執行期）、
  `/api/tools/computer-use/*`（2 個：permissions/grant 與 status，電腦操作權限）、
  `/api/audio/*`（3 個：elevenlabs/voices 與 stt-lease／tts-lease，語音租約）。

- **比對器的假陽性（5 個，實際已覆蓋）**：`/api/cron/jobs/{}/pause`、`/resume`、`/trigger` 由
  `HermesClient.cronAction(jobID:action:)` 在執行期組成同一個路徑；`/api/model/set)` 與
  `/api/plugins/{}{}` 是參考檔的文字殘留與呼叫端自填的 proxy 路由。

23 + 5 = 28，正好是 148 − 120。桌面版 API 的端點層面已經補齊，剩下的是手機跑不了的執行期。

已補上的（2026-12-07）：`/api/cron/jobs` POST/PUT/DELETE、`/api/profiles` POST/PATCH/DELETE、
`/api/messaging/*`、`/api/webhooks` POST/DELETE、`/api/env` DELETE、`/api/providers/*`、`/api/logs`、
`/api/memory/reset`、`/api/learning/node`、`/api/skills/hub/*`、`/api/curator/paused`、
`/api/gateway/restart`、`/api/hermes/update/check`，
以及設定檔封存的 `/api/profiles/{}/export`、`/api/profiles/{}/export/download`、`/api/profiles/import`、
`/api/profiles/{}/setup-command`，
以及最後這批：`/api/profiles/sessions`（跨設定檔的統一清單）、`/api/profiles/sessions/pull-requests`、
`/api/sessions/{id}/mutation-snapshot`、`/api/model/moa` GET/PUT、`/api/model/recommended-default`、
`/api/providers/oauth/nous/handoff`、`/api/ops/debug-share`、`/api/webapp-access/restart`。

---

## 4. 資料模型（`HermesIOS/Core/Models/`）

`SessionInfo`, `PaginatedSessions`, `SidebarSessionsResponse`, `SessionSearchResult`,
`SessionMessage`, `SessionMessagesResponse`, `ModelInfoResponse`, `ModelOptionsResult`,
`ModelOptionProvider`, `SkillInfo`, `ToolsetInfo`, `McpServerSummary`, `ProfileInfo`,
`CronJob`, `CronDeliveryTarget`, `MessagingPlatformInfo`, `MessagingEnvVarInfo`,
`WebhookRoute`, `WebhooksResponse`, `StatusResponse`, `WebAccessStatus`, `EnvVarInfo`,
`CuratorStatus`, `MemoryStatus`, `LogsResponse`, `AudioTranscriptionResponse`,
`AudioSpeakResponse`, `HermesConfig`, `StarmapGraph`, `FlexibleValue`,
`HermesTurn`, `HermesRole`, `HermesToolCall`, `HermesToolResult`, `HermesValue`,
`HermesStreamEvent`, `PreviewArtifact`。

`HermesTurn` 欄位：`id, role, text, reasoning, toolCalls, toolResults, createdAt, isStreaming`。
`SessionInfo` 重點：`id, title, preview, cwd, gitBranch, projectID, archived, pinned, hidden,
unread, messageCount, toolCallCount, model, provider, inputTokens, outputTokens,
actualCostUSD, startedAt, lastActive, source, profile`，以及 `displayTitle` / `subtitle` / `cost` 計算屬性。

---

## 5. 檔案產權（**每個 agent 只寫自己的資料夾**）

| Agent | 資料夾 | 必須定義的 View（名稱不可更改） |
|---|---|---|
| A | `HermesIOS/Features/Chat/` | `ApprovalSheet`、`ClarifySheet`、`ComposerQueueSheet`、`SlashCommandPalette`、`SessionStatusSheet` |
| B | `HermesIOS/Features/Sessions/` | `SessionsListView`、`SessionDetailView`、`SessionPickerView`、`ChatItemsView`、`SessionImportView` |
| C | `HermesIOS/Features/Files/` | `FilesBrowserView`、`FilePreviewScreen`、`ReviewChangesView`、`TerminalOutputView` |
| D | `HermesIOS/Features/Capabilities/` | `SkillsListView`、`SkillDetailScreen`、`ToolsetsListView`、`ToolsetDetailView`、`MCPServersView`、`MCPServerDetailView`、`AgentsListView`、`AgentDetailView` |
| E | `HermesIOS/Features/Automation/` | `RoutinesListView`、`RoutineDetailView`、`RoutineRunsView`、`MessagingPlatformsView`、`WebhooksView`、`InboxView`、`StarmapView`、`CommandCenterView` |
| F | `HermesIOS/Features/Settings/` | `SettingsHomeView`、`ConnectionSettingsView`、`AppearanceSettingsView`、`ModelSettingsView`、`ProviderSettingsView`、`VoiceSettingsView`、`MemorySettingsView`、`DelegationSettingsView`、`PluginsSettingsView`、`BillingSettingsView`、`AdvancedSettingsView`、`DiagnosticsView`、`AboutView` |

協調者另外擁有 `HermesIOS/Features/Tabs/`（五個分頁外殼），會引用上表的 View。

**共用檔案由協調者維護，agent 不得修改：**
`HermesIOS/App/`、`HermesIOS/Core/`、`HermesIOS/DesignSystem/`、`HermesIOS/Features/Preview/`、
`HermesIOS/Features/Chat/ChatHomeView.swift`、`Composer.swift`、`MessageRow.swift`、
`MarkdownText.swift`、`ModelPickerSheet.swift`、`ToolActivityStrip.swift`。

**各區自己的狀態**用 `@Observable` 類別放在自己的資料夾（例如 `SessionsStore`），
不要把新狀態加進 `HermesStore`（那是共用檔案）。

**目前由協調者代管的資料夾（2026-12-11）**：agent A 未啟動，`HermesIOS/Features/Chat/`
目前由協調者維護——C4／E2 的分組接線改了 `Features/Chat/ChatHistoryDrawer.swift`
（它與 `Features/Sessions/SessionsListView.swift` 是桌面版同一個側邊欄的兩個面）。
其餘 `Features/Chat/` 的檔案仍只有上表列出的協調者專用檔。
需要新的 API 端點時，在自己的資料夾寫 `extension HermesClient { ... }`。
需要新的共用元件時，先在自己的資料夾寫，不要動 `DesignSystem/`。

---

## 6. 已存在的畫面（不要重寫）

- `Features/Chat/ChatHomeView.swift` — 對話主畫面
- `Features/Chat/Composer.swift` — 輸入列（含附件、麥克風、送出）
- `Features/Chat/MessageRow.swift` — 訊息列、工具列、思考列
- `Features/Chat/MarkdownText.swift` — Markdown 渲染
- `Features/Chat/ModelPickerSheet.swift` — 模型選擇
- `Features/Chat/ToolActivityStrip.swift` — 執行中指示
- `Features/Preview/PreviewPane.swift` — 預覽面板（預覽/原始碼/差異）
- `Features/Preview/DiffView.swift` — 差異檢視

## 7. 命名規範（對應桌面版用語）

| 桌面（redesign 用語） | iOS 用語 | 說明 |
|---|---|---|
| Chats / Sessions | 對話 | 行程列表 |
| Agents / Profiles | 代理 | Hermes profile |
| Routines / Cron | 例程 | 排程工作 |
| Capabilities | 能力 | 技能/工具/MCP |
| Library / Artifacts | 素材 | 產出物 |
| Machines / Gateways | 機器 | 後端連線 |
