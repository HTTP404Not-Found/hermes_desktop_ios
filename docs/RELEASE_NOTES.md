# Hermes for iOS 1.0

把 Hermes desktop 移植到 iPhone 與 iPad 的第一個版本。

## 內容

- **對話**：串流回覆、Markdown 與程式碼區塊、思考過程、工具呼叫列、核准卡、澄清卡、模型選擇、工作狀態
- **記錄**：對話列表與篩選、對話詳情、外部對話匯入、對話項目面板
- **檔案**：專案樹與檔案預覽、變更審查（範圍／樹狀清單／暫存／捨棄／差異）、終端逐字稿、素材庫
- **能力**：技能、工具集、MCP 伺服器、代理、連接器、外掛、技能市集
- **自動化**：例程（含範本與執行記錄）、訊息平台、Webhooks、收件箱、記憶圖譜、指令中心
- **設定**：連線、供應商、外觀、模型、語音、記憶、委派、外掛、用量、進階、診斷、關於
- **連線**：公開閘道器的 native PKCE 登入（系統瀏覽器登入、loopback 回呼、權杖存 Keychain）、部署權杖、同機免憑證

## 這次重新上傳修掉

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
- 端對端：`scripts/verify-ui.sh` 對 `scripts/mock-gateway.py` 跑 12 項 UI 測試，涵蓋每個分頁、串流回覆、核准與澄清、對話詳情、檔案五段、設定各頁、被拒工作階段回到登入、讀取失敗可見、401 後保留工作階段
- **真實後端**：`testLiveServerCapabilities` 對本機官方 `hermes dashboard`（v0.23.6）跑 22 個分頁畫面，斷言每一頁都不出現讀取失敗；對話詳情用 seed 進去的真實訊息驗證（訊息 id 為數字）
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
