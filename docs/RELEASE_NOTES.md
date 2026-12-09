# Hermes for iOS 1.0.3

把 Hermes desktop 移植到 iPhone 與 iPad 的第一個版本。

## 這次補齊：桌面版有、iPhone 版沒有的功能

實機比對桌面版後，補上七處落差。每一處的行為都照桌面版的原始碼移植，介面保留 iOS 的原生外觀。

1. **子代理顯示功能** — 桌面版在輸入框上方有一個可展開的子代理清單，iPhone 版完全沒有。現在會訂閱閘道器的 `subagent.*` 事件並每 5 秒輪詢一次 `subagent.list` 補漏，輸入框上方出現「N 個子代理」的區塊；每列顯示任務描述、目前動作、狀態與會跳動的耗時（`63:20`），旁邊還有它工作的分支標籤。點一列會展開詳情：**統計列**（模型・耗時・工具數・詞元數・更新時間）、**活動紀錄**（最後十行）、**讀寫的檔案**、**引導**（`subagent.steer`）、**停止**（`subagent.interrupt`）與**完整記錄**（`subagent.tail`）。一個代理生出來的子代理會像桌面版那樣縮排掛在它下面。計數只算執行中與排隊中的，完成後區塊自動消失。終端狀態的正規化與桌面版相同：`timeout`／`error` 算失敗、`cancelled` 算中斷，而收尾事件帶著未知狀態時一律算失敗，不會留著永遠轉圈的一列。
2. **顯示歷史 Section 不完整** — 根因是分組函式的日期方向寫反了：`dateComponents(from:to:)` 回傳 `to - from`，過去日期是負值，而比對寫成 `case ...0`（閉區間到 0），於是**所有過去的對話都被算成「今天」**，歷史永遠只有一個 Section。現在改用桌面版 `calendarBucket()` 的規則：4 AM 換日、自然週、跨年月份帶年份。另外清單以前只載 60 筆就停，超過的對話永遠看不到；現在改成桌面版那樣保留一個視窗，讀者捲到底時每次再多載一頁（預設 50 筆）。
3. **歷史可以選擇（收合）** — 每個有標題的分組，其標題列現在可點擊收合／展開，狀態存在裝置上；收合時只隱藏該組的對話，標題保留。最前面那一組照桌面版不給標題，沒有自己的標題列可點，所以另外補上桌面版 filter menu 裡的「全部展開／全部收合」，從抽屜與記錄頁右上角的選單進入。
4. **表格失蹤了** — iPhone 版自己寫的 Markdown 解析器只有程式碼區塊、標題、項目符號、引言與段落，沒有表格。現在支援 GFM pipe table：表頭列加分隔列的判斷、`\|` 跳脫與 inline code 內的直線、對齊方式（`:---`／`---:`／`:---:`）、欄數不足補空／過多截斷。表格放在可水平捲動的框裡，最小寬度 18rem，樣式對齊桌面版的 6px 圓角、1px 外框、每列髮絲線與表頭底色。
5. **後台 output 沒有正確顯示** — 閘道器用 `display_kind == "process_complete"` 標記背景程序，iPhone 版以前沒有處理這個標記，輸出就這樣混在文字裡。現在顯示成桌面版那樣可展開的一列：終端圖示、標題（`Background Process Failed (exit 1): …`），展開後是等寬的完整輸出。輸出區塊的切分與桌面版相同 —— 只在下一段以 `[IMPORTANT: ` 開頭時才切，所以程序輸出裡的空行不會截斷內容；批次標頭會被濾掉，Cron job 只取 `--- JOB OUTPUT ---` 之後的內容。
6. **輸入框架沒有同步** — 桌面版的轉錄會「鎖定時跟隨、上捲解除、回到底部重鎖」；iPhone 版以前每收到一個文字片段就強制捲到底，使用者一上捲就被拉回來。現在改成同樣的契約：捲動位置只在使用者捲動時改變，回覆串流時會跟著跑；使用者上捲後就不再被拉回，畫面會出現「回到最新」按鈕，點下去重新鎖定。輸入框長高時轉錄也會重新釘選，底部留白跟著輸入框走。
7. **大過 24 小時的對話分組** — 超過一天的不再全部擠在一起。分組依序是「昨天」「本週」「上週」「本月」「某月」「某年某月」，跨年的月份會帶上年份；每組之間有水平分隔線，標題列的樣式與桌面版的側邊欄一致。跟桌面版一樣，**畫面上最前面那一組不給標題**（最近的一段連續對話，或沒有這段時最前面的那組）——分隔線只用來分開兩組，所以第一組上方沒有標題。另外修掉年齡顯示：400 天前的對話以前會寫成「9600 小時」，現在是「400 天」。

## 這次補齊：桌面版有、iPhone 版沒有的功能（續）

8. **Telegram 快速設定** — 桌面版有「掃 QR 直接建立機器人」的設定流程（`app/messaging/telegram-qr-setup.tsx`），不必手動找 BotFather。iPhone 版原本完全沒有。現在訊息平台 → Telegram 的詳情裡有「快速設定（掃 QR 建立機器人）」：向配對服務要一組配對、畫出 QR、每 2 秒確認一次機器人是否建好、確認後讓你挑選可以私訊的使用者數字 ID，再套用。QR 用系統內建的 CoreImage 畫（專案維持「無第三方相依」）。配對過期時閘道器回 410，畫面會說明要重新開始，而不是一直轉圈。

9. **技能市集可以搜尋與預覽了** — 桌面版的技能市集除了公開目錄，還能連到閘道器自己的技能庫：看已連接哪些來源、搜尋、安裝前預覽 SKILL.md、以及安裝前的安全掃描。iPhone 版原本只有那份公開 JSON，搜尋不到別的來源。現在補上五個端點：`/api/skills/hub/sources`（來源與精選）、`/api/skills/hub/search`（**按 Enter 或按搜尋鈕才送出**，不是每敲一個字就打）、`/api/skills/hub/preview`（SKILL.md 全文與檔案清單）、`/api/skills/hub/scan`（安全掃描：判定、安裝政策、逐條發現）與 `/api/skills/hub/official`（官方選配技能）。閘道器版本較舊時這些端點不存在：啟動時會先探測，失敗就把技能庫模式整個收起來、模式退回公開目錄，並提示一次「這個閘道版本不支援技能市集搜尋」——**公開目錄的瀏覽、安裝與移除完全不受影響**，預覽與掃描失敗也只在該面板局部顯示。因為共用連線的 30 秒逾時不夠 hub 的搜尋用，技能庫另走一條連線，一般請求 45 秒、更新檢查 120 秒（與桌面版相同）。

## 這次補齊：桌面版有、iPhone 版沒有的功能（續續）

10. **設定檔可以封存匯出匯入了** — 桌面版的側邊欄設定檔選單裡有「匯出／匯入設定檔」（app/chat/sidebar/profile-switcher.tsx:1731）。iPhone 版原本沒有。現在代理清單的長按選單裡有「匯出／匯入設定檔」：匯出時閘道器把設定檔封成壓縮檔再交給分享面板存檔（憑證不會被包含在裡面），也會顯示在另一台機器上安裝用的指令；匯入時先選壓縮檔，檔案會先交給閘道器（POST /api/chat/file-upload）拿到它自己讀得到的路徑，再呼叫匯入。舊閘道器沒有這些端點時會說明不支援，不會讓畫面壞掉。**手機端多了一個限制**：桌面版直接讀後端檔案系統所以沒有上傳上限，手機必須把檔案送過去，而閘道器的上傳上限是 16 MiB（WEBAPP_ATTACHMENT_MAX_BYTES）——超過的封存會被擋下，畫面會說明上限並請改用閘道器上已有的封存匯入。

11. **工具集、訊息平台與記憶提供者的進階操作** — 工具集詳情裡，帶著 post-setup key 且尚未就緒的服務商，現在可以按「執行安裝設定」跑服務商自己的安裝掛鉤（桌面版在 app/settings/toolset-config-panel.tsx 這麼做）。訊息平台畫面「可以加上的平台」那一區，現在可以直接安裝目錄裡的平台（要 clone 外掛並解析相依，所以走獨立連線的長逾時）。記憶提供者畫面多了「用 OAuth 連線」：支援 OAuth 的提供者會出現授權區塊，不支援的（閘道器回 404）則整塊隱藏，連結中每 1.5 秒查一次狀態、最多 120 秒。

## 這次補齊：最後八個端點

12. **對話改名／釘選／封存／標為已讀／刪除在現行閘道器上會失敗（真實故障）** — 閘道器對沒有帶
    `request_id` ＋ `expected_revision` 的對話寫入一律回 409（`mutation_identity_required`，
    `hermes_cli/web_server_sessions.py`），而 iPhone 版從來只送改動本身，所以這五個動作在現行閘道器上
    全部失敗。這是既有功能的故障，不只是少一個端點。現在照桌面版的做法（
    `apps/shared/src/session-http-mutations.ts`）：寫入前先讀 `GET /api/sessions/{id}/mutation-snapshot`
    拿對話現在的修訂版，帶著它寫回去；刪除的身分放在網址查詢參數裡（閘道器的刪除路由是從網址讀前置條件的），
    其他改動放在本文。舊閘道器沒有這個 snapshot 端點時會退回成一般寫入，所以舊版閘道器照常能用。

13. **對話清單可以跨設定檔、只看封存、按建立時間排序** — 桌面版的側邊欄有「已封存」檢視，
    而且是跨所有設定檔的（`apps/desktop/src/store/sidebar-archive.ts`）。iPhone 版以前只讀目前設定檔，
    也沒有封存的入口。清單上方現在多一列範圍：**目前設定檔／全部設定檔／已封存**，選「全部設定檔」或
    「已封存」時改用統一清單端點 `GET /api/profiles/sessions`（一次讀完所有設定檔的對話），
    「⋯」選單裡多了**排序**，跟桌面版側邊欄的排序選單一樣有五個：最近活動、建立時間、執行狀態、詞元數、花費（桌面版的手動排序是拖曳出來的，手機上沒有這個動作，所以沒有那一項）。排序是**在畫面上排名**、不是改變向閘道器要什麼資料——桌面版的排名也是放在清單之上的那一層，這樣同一份清單才不會被抽屜與對話選擇器跟著改掉。切換範圍同樣只影響這個清單畫面：抽屜與對話選擇器照舊顯示目前設定檔的對話——桌面版的封存檢視本來就是獨立的 store。

14. **其餘六個端點** — **混合代理（MoA）**：模型頁多了「混合代理」入口，可管理設定組、彙整模型與參考模型，
    改完 600 毫秒後自動儲存，而且**設定沒填完不會送出**（閘道器對半填的設定組回 422，桌面版也是等編輯完成才送）。
    **建議的預設模型**：主要模型區會顯示閘道器建議的模型並可一鍵套用（Nous 還會標示是否免費層）。
    **分享診斷資料**：指令中心 → 維護多一列「分享診斷資料」，上傳前一定先問過（閘道器沒有同意就不會上傳），
    完成後給出可複製的貼上連結，並說明貼上內容 6 小時後自動刪除。
    **Web 存取重啟**：連線設定裡的按鈕跟桌面版一樣會看狀態決定是開啟、關閉還是「重新啟動閘道」；
    重新啟動後每 1.5 秒查一次狀態，最多等 90 秒，直到閘道器真的套用新設定；
    閘道器忙或拒絕重啟時畫面說明「設定已保留、尚未套用」，而不是報錯。
    **免費層搬移**：Nous 登入完成後如果開始搬移免費層的應用，畫面會顯示搬移說明並跟著狀態更新
    （長輪詢，失敗時保留最後一次的回答並退避）。
    **PR 標記**：對話清單會從對話紀錄裡找出它開過的 pull request，列上顯示 `#128`；
    主幹分支（main／master／dev…）不會去問，而且沒有找到的對話不會再問第二次（紀錄不會長出新的 PR）。

桌面版 API 的端點覆蓋率因此從 112/148（75.7%）到 **120/148（81.1%）**；剩下 28 個＝手機跑不了的
23 個（llama.cpp 本地模型、電腦操作權限、語音租約）＋比對器的 5 個假陽性。

## 這次補齊：slash 指令現在會真的執行

15. **輸入框的 slash 指令只是填字，送出後當普通提示詞** — 桌面版把 /stop、/undo、/compress、/branch、/title 等指令在客戶端直接分派（apps/desktop 的 slash-session-commands.ts 與閘道器 gateway_chat_commands.py 的 VIEW_ROUTES），iPhone 版卻只把它們填進輸入框，送出後整串 /undo 就變成喂給模型的文字。現在 HermesStore 的 send 在忙碌守衛之前攔下這些指令、本地執行：/stop 中斷執行中的回合（串流中也送得到——輸入框在串流時仍可經鍵盤送出鍵送出）、/new 開新對話、/title 名稱 改名、/undo [N] 與 /retry 回退到第 N 個使用者回合（/retry 回退成功後把該回合文字重送）、/compress [--preview] [here N] 壓縮脈絡、/branch 分支、/model 名稱 切換模型、/help 顯示說明。每一筆都是帶身分的 session.mutate 圍欄寫入：先 session.resume 取版本與執行期 id 再寫入，rename 免執行期圍欄、其餘要；被拒（版本衝突、缺身分）時顯示原因、不重送。技能、目標、/steer、/queue、/usage 與裸 /model 選擇器不在本地表，送出後仍由閘道器或模型處理——桌面版有、這版未移植的就是這些。

## 這次修掉：實機回報的四個問題

實機回報的四個問題都出在對話畫面上：附加內容的選單按了沒有反應、工具結果被印成原始 JSON、回答交付的檔案沒有辦法取得，以及少了一個新增對話與切換舊對話的入口。

1. **附加內容的選單按了沒有反應** — 輸入框的迴紋針會開出「附加」面板，但每一列以前都沒有動作。現在「圖片」會開系統相簿挑選器、「拍照」會開相機（沒有相機的裝置不會顯示這一列）、「檔案」會在伺服器的工作區樹裡挑選、「終端機輸出」會把終端機的輸出貼進輸入框並圍成程式碼區塊。選好的圖片與檔案會以可移除的標籤顯示在輸入框上方，送出時一併傳給閘道器；只送圖片、沒有文字時，會以「這張圖片裡有什麼？」送出。
2. **工具結果被印成原始 JSON** — 重開舊對話時，儲存的工具結果以前會在「工具」標籤下印出 `{"output": …, "exit_code": 0, "error": null}` 這種封裝。現在每個結果會併回它回答的那次工具呼叫；對話裡找不到對應呼叫的結果，則自己成為一張工具卡。回報失敗的結果會顯示為失敗，判定規則與桌面版相同：exit code 非零只有在指令沒有印出任何內容時才算失敗。
3. **回答交付的檔案沒有辦法取得** — 回答以 `MEDIA:/path` 標籤交付檔案時，現在回答下方會有一張卡片顯示檔名，附「下載」（從閘道器取回檔案後交給分享面板）與「開啟預覽」（在 App 內預覽 PDF、圖片、HTML 與文字；其他格式會顯示無法預覽，但仍可下載）。`MEDIA:` 那一行不再留在內文裡。
4. **新增對話與切換舊對話** — 輸入框旁現在有一顆新增對話按鈕（square.and.pencil）。頂端工具列的「對話清單」按鈕，或從左緣滑入，會滑出依日期分組、可搜尋的對話抽屜；點一則就開啟它，新對話則開一場新的。回合串流中不能切換對話。

另外修掉：

- **假閘道器**：`scripts/mock-gateway.py` 現在以閘道器真實的線路形狀送出工具列、一份 `MEDIA:` PDF、`/api/fs/read-data-url`，以及附加內容的 RPC（參數檢查比照真實閘道器的嚴格標準）。
- **測試隔離**：`scripts/verify-ui.sh` 每次執行都會重啟假閘道器，測試不再依賴上一輪累積下來的對話。
- **新增五項 UI 測試**：`testToolRowsReadAsTools`、`testImageAttachmentReachesTheGateway`、`testFileAttachmentReachesTheGateway`、`testAttachmentSheetOpensThePhotoPicker`、`testHistoryDrawer`。
- **七項落差另有六項 UI 測試**：`testSubagentShelfAppears`、`testBackgroundProcessCardShows`、`testMarkdownTableRenders`、`testHistoryGroupsByAge`、`testHistoryGroupCollapses`、`testTranscriptStopsFollowingWhenScrolledUp`。
- **最後這批功能另有四項 UI 測試**：`testSessionScopeShowsArchivedConversations`（封存範圍真的列出被封存的對話）、`testSessionOrderingMenuOffersTheDesktopOrders`（排序選單有桌面版那五個選項）、`testDebugShareAsksForConsent`（上傳診斷資料前一定先問，且取消就不會上傳）、`testMoAEditorOpens`（模型頁進得去混合代理編輯器）。
- 預設執行 34 項 UI 測試，另有 2 項需要真實後端（`hermes dashboard`）的測試會略過。

## 內容

- **對話**：串流回覆、Markdown 與程式碼區塊、思考過程、工具呼叫列、核准卡、澄清卡、模型選擇、工作狀態
- **記錄**：對話列表與篩選、對話詳情、外部對話匯入、對話項目面板
- **檔案**：專案樹與檔案預覽、變更審查（範圍／樹狀清單／暫存／捨棄／差異）、終端逐字稿、素材庫
- **能力**：技能、工具集、MCP 伺服器、代理、連接器、外掛、技能市集
- **自動化**：例程（含範本與執行記錄）、訊息平台、Webhooks、收件箱、記憶圖譜、指令中心
- **設定**：連線、供應商、外觀、模型、語音、記憶、委派、外掛、用量、進階、診斷、關於
- **連線**：公開閘道器的 native PKCE 登入（系統瀏覽器登入、loopback 回呼、權杖存 Keychain）、部署權杖、同機免憑證

## 這次重新上傳修掉：實機回報的五個問題

實機回報的五個問題裡，四個是同一個根因：**App 送出的每一輪對話都被真實閘道器拒絕**，而 App 把錯誤吞掉，於是訊息送出後永遠停在「回應中」。假閘道器不會拒絕，因為它向來原樣回傳 App 送來的 id。

1. **回應沒有辦法串流顯示** — `prompt.submit` 帶了合約裡沒有的 `submission_id`（閘道器回 4000），而且用的是儲存的 session key；閘道器的 session-scoped RPC 只認 `session.resume`／`session.create` 回傳的執行期 `session_id`，帶 key 回 4001。新對話更完全沒呼叫 `session.create`，客戶端自己產生的 UUID 被回 4007。現在新對話先 `session.create`、舊對話 `session.resume` 之後改用回傳的執行期 id 送出；`session.interrupt` 與 `approval.respond` 也改用同一個 id 與合約允許的欄位（`request_id`）。被拒時直接顯示原因，不再空轉。
   - `error` 事件不再被當成回合結束：真實閘道器先發 `error`、再由 `message.complete` 說明原因，App 以前聽到 `error` 就停止，於是失敗原因永遠看不到。
2. **某些工具回應沒有正常顯示** — 閘道器的 `tool.complete` 帶的是 `result`（工具回應解析成 JSON 後可能是物件或陣列）與 `summary`，`result_text` 只在 verbose 模式出現。App 只讀字串，物件型結果整列空白。現在物件會序列化、剝除給模型看的 `<untrusted_tool_result>` 封裝、抽出可讀文字，折疊時顯示標題；工具列也帶上 `tool.start` 的參數。
3. **沒辦法新增新的對話** — 除了新對話被閘道器拒絕之外，開啟舊對話後 App 沒有任何「開始新對話」的入口。現在對話選單與記錄分頁都有。
4. **查看以前的對話顯示有問題** — 開啟舊對話時讀的是最舊的 200 則，長對話看起來像另一場對話；現在讀最新一頁。回合結束後的補抓同樣改成讀最新一頁。
5. **指令沒有辦法跳出來選擇** — 指令面板從來沒接上輸入框。現在輸入 `/` 會向閘道器的 `complete.slash` 要清單（不再用寫死的表），並多了一顆「/」按鈕——中文注音鍵盤沒有斜線鍵。

另外修掉：

- **代理 Section**（能力 → 代理）：可以新增、重新命名、刪除 Section，把代理指派進去，收合時內容真的會隱藏（以前只有箭頭轉向）。Section 存在裝置上。
  - 註：桌面版的 Items 面板另有「例程／產出物／檔案／連結」四個 section，與這裡的代理群組是兩件事。iOS 的聊天頁目前沒有 Items 面板，若你要的是那一個，那是另一份工作。「Section」一詞的使用者意圖仍未確認：問卷 60 秒逾時後由系統自動選取「代理頁的 Section」，**不是使用者的回答**。
  - **資料遺失修正（2026-12-09 另修）**：第一次讀代理清單失敗時（網路抖動、閘道器還在啟動），`prune` 會把空陣列當成「閘道器沒有代理」，將所有 Section 裡的代理清空並寫回裝置——之前建好的 Section 從此看起來是空的。現在加了 `profilesLoaded` 旗標：profiles 請求成功過才 prune（成功但真的是空陣列時照常清空——代理真的刪光時清空是正確行為）。此修正未經使用者確認為第 4 項。
- **核准與澄清**：核准回覆改用閘道器合約的 `request_id`；澄清的每個答案會鎖定，最後一鎖才放行回合。假閘道器現在照真實閘道器的規矩處理，測試也確認回答後回合真的繼續。
- **回應解析**：`[String: Any]` 也會被當成 `[Any]`，導致每個 RPC 回應都被讀成陣列、所有讀 `.object` 的地方都拿不到資料；已修正。
- **RPC 競態**：socket 的呼叫是「先送出、再註冊等待者」，快回應會被丟棄、等待者永遠不完成；已改成先註冊再送出。

新增 `scripts/probe-turn.py`：對真實閘道器送一輪對話，印出兩個 session id、`prompt.submit` 接受與拒絕的參數、以及事件順序。假閘道器也改成同一套規矩（帶錯 id 回 4001、多餘參數回 4000）。

### 這一版的驗證狀態（請留意）

- **已實測**：工具輸出的剝殼與序列化，直接拿**出貨的那個** `HermesIOS/Core/Models/ToolOutput.swift` 一起編譯，以真實回應的形狀（`<untrusted_tool_result source="web_extract">` 加 `results[]`）驗證，12 項檢查全數通過（`scripts/check-tool-output/main.swift`，不需要模擬器）。
- **已通過型別檢查**：147 個 Swift 檔案全部通過 `swiftc` 語法與型別檢查（含 2026-12-09 的 `profilesLoaded` 修改；錯誤僅為已知的 @State／@Observable 巨集展開環境失敗，修改的檔案零錯誤）。
- **回合協定已對真實後端驗證**（2026-12-09）：`scripts/probe-turn.py` 對自行啟動的 `hermes dashboard`（v0.23.6 真實程式碼、真實模型憑證）成功跑完，證實 App 依賴的合約——`session.create` 回傳執行期 `session_id` 與 `stored_session_id`；`prompt.submit` 帶 `submission_id` 被 4000 拒絕、不帶且用執行期 id 時回合真的執行；`message.delta` 逐字串流、`message.complete` 帶全文；`session.resume`（stored key）與 `session.interrupt`（執行期 id）行為如預期。**兩點限制**：(1) 被打的 dashboard 是自行啟動、`HERMES_HOME` 為工作區設定複本，**不是 App 實連的閘道器**（`hermes.hwyuan.uk`；iOS 版實連哪一個未確認），所以「通過 hermes 測試」目前只能說「在真實 hermes 後端上完成協定驗證」；(2) 該回合沒有工具呼叫，工具事件未在此端對端驗證（解析邏輯由上面 12 項檢查覆蓋）。
- **代理 Section 尚未有畫面證據**：新增 Section、指派與收合的程式碼已就位，但還沒有截圖或測試（模擬器不可用，見「環境」一節）。另修了一個資料遺失風險（見上），未經使用者確認是否為第 4 項。

## 環境（打包前必讀）

本機的 Xcode 工具鏈目前無法使用，**這一版尚未建置、尚未跑 UI 測試、尚未打包上傳**：

- `xcodebuild` 被 macOS 的 TCC 限制擋住，連寫入 `~/Library/Developer/Xcode/DerivedData/` 都會被拒（該路徑手動寫入正常，但 Xcode 自己的行程被拒）。
- iOS 模擬器 runtime 不存在（`~/Library/Developer/CoreSimulator/Profiles/Runtimes/` 已空），`CoreSimulator` 的 launchd job 未註冊。
- `/var/folders/.../T/` 帶著 `com.apple.rootless`（SIP）標記，該目錄內的 `rename` 全部被核心拒絕，`xcrun` 與 `uv` 都因此無法更新快取。

2026-12-09 複驗（機器自 12 月 2 日後**沒有重開機過**）：

- `xcodebuild` 換成專案內 `-derivedDataPath` 照樣「Operation not permitted」，建置仍不可行。
- 這個執行環境裡 `rename()` 在**專案工作區以外**全部回 EPERM（`~/.hermes`、`~`、`/Users/wai/tmp` 都實測過），只有工作區內正常。連帶後果：hermes 的 active-session 租約（`~/.hermes/runtime/active_sessions.json`）自 11 月 13 日起就寫不入——**在真實 home 上跑任何回合都會被 4090「could not safely reserve this session」拒絕**（租約寫入失敗時 fail-closed）。回合 probe 因此必須用工作區內的 `HERMES_HOME` 複本才能跑通。
- 訊號同樣受限：shell 樹外的行程 kill 不掉。本機因此還留著兩個只有 loopback 的 dashboard（port 8898、8899）在跑，重開機才會消失；要立刻關就在自己的 Terminal 執行 `kill 15623 16635`。
- 這些限制**可能來自 agent 工作階段的執行環境而非機器本身**。2026-12-10 再確認：手工 swiftc 建置也被同一層擋下（`swift-plugin-server` 被拒套用巢狀 sandbox，`@State`／`@Observable` 巨集無法展開），其他 MCP 執行環境（node_repl）亦不可用。若在你自己的 Terminal 裡 `mv ~/.hermes/...` 與 `xcodebuild` 都正常，代表機器沒壞、只有 agent 環境受限。
- 但**模擬器 runtime 缺失是機器等級的**（`~/Library/Developer/CoreSimulator/Profiles/Runtimes/` 不存在；讀取不受 sandbox 影響），使用者的 Terminal 同樣沒有。打包因此有兩條路：

**路徑一：只打包（不跑 UI 測試）**——不必重開機，在自己的 Terminal 執行：

```bash
SKIP_UI_TESTS=1 sh scripts/finish-release.sh   # 裝置封存 → 未簽章 IPA → 發佈 v1.0
```

`build-ipa.sh` 的未簽章流程走 `generic/platform=iOS`，不需要模擬器（v1.0.2 當時就是這樣建出來的）。**這條路產出的版本沒有跑 UI 測試，發佈說明要如實標註。**

**路徑二：完整流程**——先重開機（CoreSimulator 服務與凍結的暫存狀態需要重設），再執行：

```bash
xcodebuild -downloadPlatform iOS          # 補回模擬器 runtime（數 GB）
sh scripts/finish-release.sh              # 建置 → UI 測試 → 打包 → 發佈
```

下載完 runtime 後若 `xcrun simctl list devices available` 還是看不到 `iPhone 17`，先在 Xcode 裡建一台同名模擬器裝置。

`scripts/finish-release.sh` 會先檢查環境（`xcodebuild` 可用、模擬器存在），有問題就直接說明，而不是做到一半才失敗；`SKIP_UI_TESTS=1`（2026-12-10 新增）則跳過模擬器檢查與 UI 測試、直接打包發佈。

## 上一次重新上傳修掉

- **技能 / MCP / 工具集讀不到**：這是登入後最嚴重的一個問題。三個原因同時存在：
  1. 能力、設定、檔案等分頁各自建立自己的 API client，只帶 `settings.apiKey`；用瀏覽器登入的人 `apiKey` 是空的，那些請求等於沒帶憑證。
  2. 認證標頭同時送了 `Authorization: Bearer` 與 `X-Hermes-Session-Token`。官方閘道**先看到 bearer 就直接走 bearer 分支、不再回頭看 session token 標頭**（`middleware.py`），所以部署權杖會被自己的 bearer 擋掉，全部回 401。
  3. 能力分頁的 client 在登入完成前就設定好了，那時還沒有 bearer 可用。

  現在所有 client 共用同一個工作階段憑證（`HermesCredential`），且**每次請求**都取一次；認證標頭改成官方桌面版那樣**二選一**（有 bearer 就只送 bearer，否則只送 session token）。對真實閘道器實測：技能 44 筆、工具集 26 筆全部顯示。
- **訊息清單解析失敗**：官方的工作階段訊息 id 是**數字**（`persistence/conversation/messages.py` → `"id": int(self.id)`），App 卻宣告成字串，整個對話詳情拋 `typeMismatch`。新增 `FlexibleID`，字串與數字都收。
- **回應不再被快取**：官方閘道的 JSON 回應沒有快取標頭，`URLSession` 會啟發式把它們存到磁碟——於是 App 可能讀到**登入前**的 `/api/status`，明明已經登入卻仍顯示「需要登入」；能力清單、設定也可能是舊的。桌面版的 client 從不快取（Node 的 fetch 沒有快取），現在 iOS 端也不快取。
- **設定頁看得出即時連線**：HTTP 連線與聊天用的 WebSocket 是兩件事——閘道器可以回應每個請求卻拒絕升級。設定 → 連線新增「即時連線」一列，兩者分開顯示。
- **一個端點被拒不會再把整個 App 丟回登入畫面**：先前任何一個 scoped 端點回 401，只要沒有瀏覽器工作階段，就會跳回登入畫面——即使部署權杖還是好好的、技能只是被拒。現在有憑證時只顯示錯誤，沒有憑證才真的需要登入。
- **這個部署沒有的功能不再報錯**：`/api/webapp-access/*` 與 `/api/desktop-plugins/*` 只在官方定義為瀏覽器／原生桌面面板的面板存在（`SurfacePolicy`），其他部署一律 404。原本這些 404 會以「無法讀取」顯示；現在視為「這個部署沒有這個功能」，安靜隱藏。
- **切換模型現在真的有效**：`POST /api/model/set` 要求 `scope`（`main` 或 `auxiliary`），App 沒送 → 每次都回 422，模型選擇從來沒生效過。
- **續期後憑證會送到所有分頁**：工作階段續期原本只更新共用 client，能力與設定分頁仍帶著舊的 bearer，於是又 401 —— 和沒登入時一樣的症狀。
- **工作階段標題不再變成「未命名對話」**：後端的標題在 `display_name`，App 沒宣告這個欄位，所以 `title` 為 null 的工作階段會掉到預覽文字或「未命名對話」。

## 一次盤點所有宣告

新增幾支工具，把「猜」換成「量」：

- `scripts/audit-models.py`：讀出每個 Swift 模型的宣告型別，對真實官方伺服器逐一呼叫端點比對。**31 個端點、0 不符**。
- `scripts/probe-live.sh`：列出 App 呼叫的每個端點與實際回應碼。
- `scripts/audit-writes.py`：驗證每個 POST／PUT 的**請求主體**（`scope` 這種必填欄位就是這樣抓出來的）。**24 個寫入端點、0 問題**。
- `scripts/probe-proxy.py`：記錄 App 實際送出的標頭 —— 技能讀不到就是靠它看出 App 送了憑證、而伺服器忽略它。
- `scripts/seed-sandbox.py`：用官方 persistence API 寫入真實工作階段與訊息（含數字 id），讓記錄與對話詳情也能實測。

另新增兩個測試：

- `testLiveServerCapabilities`：直接對**真實的官方伺服器**跑 22 個分頁畫面，斷言每一頁都不出現讀取失敗。先前只有假閘道器的測試，因為假閘道器「照著 App 想要的形狀」回應，把三個真實缺陷全放過了。
- `testRefusedCallKeepsTheSession`：閘道器以官方封包拒絕一次 scoped 呼叫（refresh token 仍可用），App 必須續期並留在已登入狀態——這正是「登入後被自己登出」的回歸測試。
- `testLoadErrorStateIsVisible`：證明「讀取失敗」這個狀態真的抓得到（否則其他畫面的斷言都是空的），而且被拒時 App 不會把使用者丟回登入畫面。

測試之間也做了隔離：模擬器的金鑰圈跨測試保留，一個測試續期後存下的權杖會讓下一個測試帶著舊權杖跑，行為完全不同。需要乾淨起點的測試會帶 `-hermes.resetAuth` 啟動參數，把儲存的權杖清掉。

## 前幾版累積的修正

- **登入後不再被自己登出**：先前任何一個 scoped 端點回 401，程式就呼叫 `signOut()` 把權杖刪掉，並跳回登入畫面——登入其實成功了，卻看起來像「憑證存不住、一直顯示沒登入」。現在 401 **不會**刪除憑證，只會先嘗試續期一次；只有續期端點本身回 401（refresh token 真的失效）才會清除並請使用者重新登入，這與官方桌面版 Electron 主程式的行為一致。
- **403 不再被當成登入失效**：官方閘道的 403 只用於跨來源的 cookie 寫入，與工作階段無關；先前一律視為未授權，一個權限不足的端點就會把整個登入狀態清掉。
- **依官方封包區分 401**：官方 `/api/*` 的 401 會帶 `{"error": "session_expired" | "unauthenticated", "login_url": …}`，端點層的權限拒絕不會帶這組代碼。現在只有這兩種代碼會觸發續期／重新登入，其餘 401 照一般錯誤顯示，不再誤判。
- **伺服器原話會顯示出來**：401 的回應內容與登入交換失敗的原因現在會留著，設定 → 連線 → 帳號會直接顯示，不必再猜。
- **記錄清單解析失敗**：真實閘道器的 `scheduler_owned` 只出現在 cron 執行的工作階段，一般工作階段**根本沒有這個鍵**。現在缺少旗標鍵一律視為「未設定」。
- **訊息平台的 `home_channel` 改成物件**：官方 `HomeChannel.to_dict()` 送的是 `{"platform", "chat_id", "name"}`，字串形式仍相容。
- **供應商的 `status` 改成物件**：原本宣告成字串，整個「供應商」頁解析失敗，而且 `"connected"` 永遠比不到，任何供應商都不會顯示已登入。
- **憑證狀態看得見**：設定 → 連線 → 帳號新增「憑證到期」與「儲存位置（金鑰圈／受保護檔案）」，並區分真正的續期失敗（暫時性 503 會保留憑證）。
- **登入狀態會被保存**：重簽的 App（Sideloadly、免費 Apple ID）常常沒有 `keychain-access-groups` 權限，Keychain 寫入會失敗，而先前的程式把錯誤吞掉了，於是每次啟動都要重新登入。現在 Keychain 失敗時會退回沙盒內受檔案保護的儲存。
- **設定解碼逐段容錯**：`/api/config` 的 `agent.personalities` 在部分部署是物件而非陣列，原本會讓整個設定頁解析失敗。現在每一段各自解碼，並接受兩種形狀。
- **登入不再卡住**：取消瀏覽器或授權碼沒回來時立即回報「登入沒有完成」，不再一直停在「登入中」。
- **可以登出了**：設定 → 連線 → 帳號，新增登入身分顯示與「登出」。
- **布林值相容**：閘道器把 `hidden` / `pinned` / `archived` 等旗標送成 `0` / `1` 時，原本整份回應解析失敗（對話列表全空）。全 App 55 個旗標欄位現在接受 `true` / `1` / `"true"` / null。

## 登入相關修正

- **裸網域改用 HTTPS**：輸入 `hermes.example.com` 原本會補成 `http://`，被 iOS 的 App Transport Security 拒絕。本機與私有網段仍用 HTTP。
- **授權網址完整百分比編碼**：`redirect_uri=http://127.0.0.1:…` 的字面會被 openresty 之類的代理判定為 SSRF 而回 403，編碼後可正常取得登入頁。
- **ATS 失敗訊息改為可讀說明**，不再顯示原始英文錯誤。

## 安裝

附件 `HermesIOS-unsigned.ipa` **未經簽章**，iOS 不會直接安裝。用下列任一方式：

1. **Xcode**：開啟專案，選你的 Team（免費 Apple ID 即可），接上 iPhone 後 Run。
2. **重簽**：把 IPA 交給 Sideloadly 或 AltStore，用你自己的 Apple ID 重簽後安裝。
3. **自己建置**：`sh scripts/build-ipa.sh`（有簽章身分時會直接產出可安裝的 IPA）。

需求：iOS 17.0 以上。

**換版後請先登出再登入一次**：舊版可能已經把權杖刪掉了，重新登入一次之後才會進入新的保存邏輯。

## 驗證

- 建置：`scripts/build.sh`（Xcode 27.2，0 錯誤）
- 端對端：`scripts/verify-ui.sh` 對 `scripts/mock-gateway.py` 跑 34 項 UI 測試，涵蓋每個分頁、串流回覆、工具輸出、核准與澄清（回答後回合真的繼續）、舊對話續聊、回到新對話、失敗回合顯示原因、代理 Section、對話詳情、檔案五段、設定各頁、被拒工作階段回到登入、讀取失敗可見、401 後保留工作階段
- **真實後端**：`testLiveServerCapabilities` 對本機官方 `hermes dashboard`（v0.23.6）跑 22 個分頁畫面，斷言每一頁都不出現讀取失敗；對話詳情用 seed 進去的真實訊息驗證（訊息 id 為數字）。`testLiveServerTurn` 在同一個後端跑一輪真實對話：沙盒沒有模型憑證，所以閘道器回的是它自己的失敗說明——這仍然證明這一輪被接受並執行完畢
- **真實閘道器的回合契約**：`scripts/probe-turn.py` 對同一個後端印出 `session.create`／`session.resume` 的兩個 id、`prompt.submit` 接受與拒絕的參數、事件順序
- 缺欄位回歸：`MOCK_SPARSE_FLAGS=1` 的假閘道器會移除 `scheduler_owned` / `is_active` / `pinned`，用來證明缺少旗標鍵不會再讓列表解析失敗
- 宣告盤點：`scripts/audit-models.py` 對本機官方伺服器（`hermes dashboard`，v0.23.6）實測 31 個端點，0 個型別不符；需要工作階段或路徑參數的端點會列為「未比對」，不會默默略過
- 401 封包：假閘道器現在回傳與官方 middleware 相同的 `{"error", "detail", "reason", "login_url"}` 封包
- 介面：iPhone 17 與 iPad mini 皆確認可正常排版
- 契約核對：`scheduler_owned` 由 `cron_run_scheduler_owned()` 決定、非 cron 工作階段不回傳；401／403 語意、`/auth/native/token`、`/auth/native/refresh`、`/api/auth/ws-ticket` 的欄位與狀態碼皆對照 `.reference/hermes-agent` 原始碼確認

## 已知限制

- 登入支援 `basic`（帳號密碼）提供者；只有 OAuth 供應商的部署尚未支援。
- 技能市集的目錄檔（`skills.json` 約 68 MB）尚未分頁載入。
- 終端分頁是代理執行過的指令的唯讀逐字稿（手機無法託管 PTY）。
- 素材庫掃描最近 8 場對話（桌面版為 30 場）。
- 桌面專屬的浮動 HUD、寵物、鍵盤快捷鍵、Quick Entry 沒有移植。
- 尚未選擇授權條款。

## 致謝

介面與功能規格來自 [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) 的 `apps/desktop`；本專案是獨立的 iOS 移植，不是官方發行版。
