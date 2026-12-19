<div align="center">

# Hermes for iOS

**把 Hermes 桌面代理搬到 iPhone 與 iPad 的原生版本。**

[English](README.md) · **繁體中文**

<img src="https://img.shields.io/badge/iOS-17.0%2B-000000?style=for-the-badge&logo=apple&logoColor=white" alt="iOS 17.0+">
<img src="https://img.shields.io/badge/Xcode-27-147EFB?style=for-the-badge&logo=xcode&logoColor=white" alt="Xcode 27">
<img src="https://img.shields.io/badge/Swift-5.9-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 5.9">
<img src="https://img.shields.io/badge/dependencies-0-00F279?style=for-the-badge" alt="無第三方相依">
<img src="https://img.shields.io/badge/UI%20tests-39-00C853?style=for-the-badge" alt="39 項 UI 測試">

</div>

這是 [Hermes desktop](https://github.com/NousResearch/hermes-agent)（Electron + React 的代理工作區）的 SwiftUI 原生移植。功能相同，版面依 iPhone 的習慣重排：底部五分頁、推入式導覽、以 sheet 取代浮動面板、下拉刷新、左滑動作、長按選單。

它連的是你自己的閘道器。指向你已經在跑的 Hermes 伺服器——對外服務且需要登入的、帶部署權杖的，或就在同一台機器上的。

<p align="center">
  <img src="docs/screenshots/chat-streamed.png" width="300" alt="對話：串流回覆、思考過程與工具列">
</p>

<table>
<tr><td><b>會串流的對話</b></td><td>逐字回覆，支援 Markdown 與程式碼區塊；思考過程可折疊；工具呼叫附輸出與耗時，工具結果會併回它回答的那次呼叫，失敗的結果顯示為失敗；輸入 `/` 會列出這個閘道器的指令；停止鍵會中止手機上的這一輪並斷開連線。迴紋針的「附加」面板可以加入相簿圖片、拍照、從伺服器工作區挑選檔案，或把終端機輸出貼成程式碼區塊，選好的項目以可移除的標籤顯示在輸入框上方，送出時一併傳給閘道器。回答交付檔案時會有一張卡片，可以下載或直接在 App 內預覽。輸入框旁有新增對話按鈕；「對話清單」或從左緣滑入可以拉出依日期分組、可搜尋的對話抽屜。工具列的「命令」按鈕開出可搜尋的命令面板——開新對話、開啟對話、跳到常用設定頁——搜尋欄則在正在讀的對話裡找訊息。數學公式也會畫：顯示級公式由 App 自製的子集渲染器繪製（桌面版用 KaTeX，手機沒有 JS 引擎），句內公式轉成 Unicode，句子保持文字流暢。</td></tr>
<tr><td><b>核准與澄清</b></td><td>代理需要授權或答案時，會有一張卡片擋住這一輪，直到你選擇——一次、永遠允許、附理由拒絕，或回答它的問題。狀態頁另有單場 YOLO 開關——只繞過那一場對話的核准（閘道器自己的旗標）。</td></tr>
<tr><td><b>用登入，不是貼權杖</b></td><td>對外的閘道器走 RFC 8252 的 native PKCE：系統瀏覽器開它的登入頁，授權碼回到一個臨時的本機監聽器，權杖存進 Keychain。</td></tr>
<tr><td><b>工作區帶著走</b></td><td>專案樹、檔案預覽、可暫存與捨棄的變更審查、代理執行過的 shell 逐字稿，以及最近對話產出的素材庫。</td></tr>
<tr><td><b>子代理，照桌面版的樣子</b></td><td>輸入框上方的架子計算一輪生成的執行並列出來：任務、現在在做什麼、狀態，以及持續計時的耗時。點開一個執行可以引導它、停止它，或讀它自己的記錄。</td></tr>
<tr><td><b>多閘道器與憑證保險庫</b></td><td>連線頁保存一份本機的閘道器清單——新增、編輯、刪除、切換；每組的 API 金鑰各自存在金鑰圈裡，核記號永遠顯示實際生效的那組。憑證保險庫頁透過閘道器的 vault RPC 管理代理存的憑證：登入、付款與地址項目，加上 Bitwarden／1Password 來源與主密碼解鎖。</td></tr>
<tr><td><b>其他一切</b></td><td>技能、工具集、MCP 伺服器、代理（可分組到自訂的 Section）、連接器、外掛、技能市集、含排程與執行記錄的例程、訊息平台、Webhooks、收件匣、記憶圖譜、指令中心。</td></tr>
<tr><td><b>對齊桌面版的設定</b></td><td>連線（含多閘道器清單）、供應商、外觀、聊天、含備援的模型、語音、記憶、委派、工作區、瀏覽器、安全性、工作階段（含已封存對話頁）、憑證保險庫、外掛、用量、進階、診斷、關於。</td></tr>
</table>

## 畫面

| 記錄 | 變更審查 | 例程 |
|---|---|---|
| <img src="docs/screenshots/sessions-list.png" width="240"> | <img src="docs/screenshots/files-review.png" width="240"> | <img src="docs/screenshots/capability-routines.png" width="240"> |

| 技能 | 連接器 | 模型 |
|---|---|---|
| <img src="docs/screenshots/capability-skills.png" width="240"> | <img src="docs/screenshots/capability-connectors.png" width="240"> | <img src="docs/screenshots/settings-model.png" width="240"> |

| 終端逐字稿 | 素材庫 | 診斷 |
|---|---|---|
| <img src="docs/screenshots/files-terminal.png" width="240"> | <img src="docs/screenshots/files-library.png" width="240"> | <img src="docs/screenshots/settings-diagnostics.png" width="240"> |

## 需求

- Xcode 27 以上（以 27.2 建置）
- iOS 17.0 以上
- 沒有 Swift Package、沒有 CocoaPods——整個 App 就是一個 target 加一個 UI 測試 target

## 快速開始

```bash
git clone https://github.com/HTTP404Not-Found/hermes_desktop_ios.git
cd hermes_desktop_ios

# 建置到模擬器，只印錯誤與結果
DEVICE="iPhone 17" sh scripts/build.sh

open HermesIOS.xcodeproj
```

第一個畫面會問伺服器位址，見〈連線〉。

## 連線

### 對外服務的閘道器（需要登入）

```
https://your-host.example.com
```

當 `/api/status` 回報 `auth_required: true`，App 不會給你權杖欄位，而是顯示**登入**：在系統認證視窗開啟閘道器自己的登入頁，完成後自動回到 App，之後就維持登入狀態。

走的是閘道器的 native PKCE 流程（RFC 8252），完整實作：

1. App 產生 `code_verifier`，算出 `S256` challenge，並在 `127.0.0.1` 開一個臨時 HTTP 監聽器。
2. 開啟 `GET {base}/auth/native/authorize?provider=basic&code_challenge=…&code_challenge_method=S256&redirect_uri=http://127.0.0.1:<port>/callback&state=…`。
3. 你在閘道器的頁面完成登入，它把一次性授權碼導回本機監聽器。
4. `POST /auth/native/token {code, code_verifier}` 換取 `access_token` 與 `refresh_token`，存進 Keychain。
5. 之後 REST 帶 `Authorization: Bearer`。WebSocket 升級無法帶標頭，所以先用 `POST /api/auth/ws-ticket` 換一張 30 秒的票證，再以 `?ticket=` 連線。

> 閘道器只接受 **loopback** 重導向（`http://127.0.0.1:port/…`），不接受自訂 scheme——那個臨時監聽器就是為此存在。

iOS 會在把主機交給瀏覽器前問一次（「…想使用 127.0.0.1 登入」），按允許才會開登入頁。

### 帶部署權杖的閘道器

填入位址與權杖即可。權杖會以 `Authorization: Bearer` 與 `X-Hermes-Session-Token` 送出（閘道器實際讀的是這兩個，不是 `X-Api-Key`）。

### 同一台機器上的閘道器

`hermes desktop` 與 `hermes gateway run` 只綁 `127.0.0.1`，而且它們的 scoped 端點要求只能由 `~/.hermes/gateway.sock` 鑄造的一次性原生票證——手機拿不到。所以在模擬器指向 `http://127.0.0.1:<port>` 時，你會看到 `/api/status` 成功、其他全部 401。要用手機連，請在桌面版開啟 **Web Access**（`webapp.host: 0.0.0.0`）後登入，或使用部署權杖。

## 驗證

`scripts/mock-gateway.py` 是一台替身閘道器：酬載形狀對照 `hermes_cli/web_routers/*` 與 `apps/shared/src/gateway-contract.generated.ts`，而且狀態是真的——切換、改名、刪除都活得過一次刷新。未知路徑會回 404 並記在 log，漏掉的 fixture 就是這樣被抓出來的。

它也照真實閘道器的規矩辦事：工作階段有兩個 id（REST 與 `session.resume` 用的儲存 key，以及 `session.create`／`session.resume` 回傳、session-scoped RPC 用的執行期 id），帶錯 id 回 4001；合約裡沒有的參數回 4000。替身以前原樣回傳 App 送來的 id，所以 App 的 id 錯誤在測試裡從來不會出現。工具列以閘道器真實的線路形狀送出，另外還有一份 `MEDIA:` PDF、`/api/fs/read-data-url`，以及附加內容用的 RPC——參數檢查比照真實閘道器的嚴格標準。

```bash
python3 scripts/mock-gateway.py                                  # 127.0.0.1:8787
MOCK_AUTH=1 MOCK_PORT=8799 python3 scripts/mock-gateway.py       # 需要登入的版本
MOCK_AUTH=1 MOCK_FLAKY_BEARER=1 MOCK_SIGNED_IN_TOKEN=t MOCK_PORT=8798 \
  python3 scripts/mock-gateway.py                              # 拒絕一次呼叫，之後續期
MOCK_WHOLE_REPLY=1 MOCK_PORT=8796 python3 scripts/mock-gateway.py  # 不串流，回覆整段送達

scripts/verify-ui.sh                                             # 每次都重啟假閘道器，跑 UI 測試並匯出截圖
DEVICE="iPad mini (A20 Pro)" OUT=/tmp/ipad-shots scripts/verify-ui.sh
```

`HermesIOSUITests` 會啟動 App、對假閘道器操作，檢查那些壞掉時不會出聲的地方：串流回覆真的畫出來、工具列看得到工具產出的內容、重開的舊對話裡工具結果讀起來像工具而不是原始 JSON、圖片與檔案真的送到閘道器、附加面板會開出相簿挑選器、對話抽屜能開能切換、核准卡與澄清卡送出後回合真的繼續、舊對話能續聊、可以回到新對話、代理 Section 的新增／指派／收合、對話詳情、每個分頁，以及工作區的四個段落。假閘道器也認得提示詞——送「核准」會發核准請求，送「澄清」會問問題，送「失敗」會讓該輪以錯誤結束。

### 對真實後端測試

假閘道器是照著 App **想要**的形狀回應的，而真實的缺陷就這樣活了下來：閘道器送 `0`／`1` 的地方宣告成布林、送物件的地方宣告成字串、送記錄的地方宣告成 chat id。所以 App 也會被驅動著對上**真實的** `hermes` 後端：

```bash
# 1. 起一個隔離的官方閘道器（沒有設定、沒有憑證）
HERMES_HOME=/tmp/hermes-shape-home \
  HERMES_DASHBOARD_SESSION_TOKEN=audit-token-123 \
  hermes dashboard --port 8899 --host 127.0.0.1 --skip-build --no-open &

# 2. 寫入真實的工作階段與訊息（訊息 id 是整數）
python3 scripts/seed-sandbox.py

# 3. 把每個模型宣告與伺服器實際回應逐一比對
python3 scripts/audit-models.py          # 31 個端點，0 不符

# 4. App 會呼叫的每個端點，以及真實的回應碼
sh scripts/probe-live.sh

# 4b. 每個寫入端點的請求主體（像 `scope` 這種必填欄位就是這樣抓出來的）
python3 scripts/audit-writes.py

# 4c. 一輪真實的對話：工作階段的兩個 id、prompt.submit 的參數、事件順序
python3 scripts/probe-turn.py

# 5. App 本身，對 22 個畫面
xcodebuild test -project HermesIOS.xcodeproj -scheme HermesIOS \
  -destination "platform=iOS Simulator,name=iPhone 17" \
  -derivedDataPath /tmp/hermes-ui-dd \
  -resultBundlePath /tmp/hermes-live.xcresult \
  -only-testing:HermesIOSUITests/HermesIOSUITests/testLiveServerCapabilities

# 6. App 本身，在真實閘道器上跑一輪對話
xcodebuild test -project HermesIOS.xcodeproj -scheme HermesIOS \
  -destination "platform=iOS Simulator,name=iPhone 17" \
  -derivedDataPath /tmp/hermes-ui-dd \
  -only-testing:HermesIOSUITests/HermesIOSUITests/testLiveServerTurn
```

`scripts/probe-proxy.py` 會記下 App 實際送出的標頭並原樣轉發給真實後端——「App 有送憑證、但伺服器不看它」就是這樣才看出來的。`scripts/probe-turn.py` 則是對真實閘道器送一輪對話，把 `session.create`／`session.resume` 回傳的兩個 id、`prompt.submit` 接受與拒絕的參數、以及事件順序印出來——App 的每一輪在實機上被拒，就是這樣確認的。

目前狀態：建置乾淨；UI 測試庫現有 39 項——用 scripts/verify-ui.sh 對假閘道器執行（需要模擬器 runtime；另有 2 項需手動啟用的測試預設略過）；對真實後端的 22 個畫面測試與一輪真實對話的最後一次執行全數通過，iPad 版面以同樣方式確認。瀏覽器登入是以腳本流程對假閘道器驗證（authorize → 登入 → 授權碼 → 權杖 → Bearer 呼叫 → socket 票證，含重播授權碼會被拒）；最後一段「在系統認證視窗裡打字」無法自動化，所以 UI 測試只驗到「登入頁已開啟」，且預設不啟用。

## 打包 IPA

```bash
sh scripts/build-ipa.sh                                    # 使用 Xcode 已知的簽章團隊
TEAM=ABCDE12345 BUNDLE_ID=com.you.hermesios sh scripts/build-ipa.sh
```

有簽章身分時會封存並匯出可安裝的 IPA；沒有時仍會產出未簽章的 `build/HermesIOS-unsigned.ipa`，必須用你自己的 Apple ID 透過 Xcode、Sideloadly 或 AltStore 重簽——iOS 不會安裝未簽章的 App。免費 Apple ID 可用，但七天後失效。

最新版的未簽章 IPA 附在 [GitHub Releases](https://github.com/HTTP404Not-Found/hermes_desktop_ios/releases/latest)；每個版本修了什麼，見 `docs/RELEASE_NOTES.md`。

## 專案結構

```
HermesIOS/
  App/            入口、根視圖、分頁外殼、連線與登入畫面
  Core/
    Auth/         PKCE、loopback 回呼伺服器、登入狀態與權杖
    Models/       所有酬載型別（寬鬆解碼：微秒時間戳、可空欄位、蛇形與駝峰、...ID 鍵）
    Networking/   HermesClient（REST actor）與 HermesGatewaySocket（JSON-RPC over WebSocket）
    State/        HermesStore：連線、資料、對話串流、核准與澄清
    Storage/      AppSettings（偏好）與 Keychain（權杖）
    Voice/        語音輸入
  DesignSystem/   配色、字體、間距與可重用元件（沿用 Hermes Portal 的視覺）
  Features/       Chat / Sessions / Files / Capabilities / Automation / Settings / Preview
HermesIOSUITests/ 端對端測試
scripts/          build.sh、build-ipa.sh、mock-gateway.py、verify-ui.sh、
                 audit-models.py、audit-writes.py、probe-live.sh、
                 probe-proxy.py、probe-turn.py、seed-sandbox.py
docs/             桌面版畫面盤點、移植契約、截圖
```

## 疑難排解

| 症狀 | 原因 |
|---|---|
| 已連線，但每個列表都是空的 | loopback 閘道器只放行 `/api/status`，其餘都 401。請改用 Web Access 或權杖。 |
| 登入視窗一直沒開 | 上方那個系統同意框被關掉了。再按一次登入並按允許。 |
| 裝了 IPA 卻沒反應 | 那是未簽章的檔案，請用自己的 Apple ID 重簽。 |
| 一週後 App 不能用 | 免費簽章到期，重新建置並安裝。 |
| 技能市集是空的 | 目錄是從 GitHub Pages 抓的 ~68 MB JSON，尚未分頁，慢網路會載不完。 |

## 已知限制

- 登入支援 `basic`（帳號密碼）提供者；若部署只提供 OAuth 供應商，會停在它的登入頁。
- 技能目錄是一份大 JSON（`skills.json` 約 68 MB），沒有分頁或串流載入。
- 終端分頁是唯讀逐字稿——手機無法託管 PTY。
- 素材庫在裝置上掃描最近八場對話；桌面版掃三十場。
- 桌面專屬介面沒有移植：浮動 HUD、寵物、鍵盤快捷鍵、Quick Entry 小視窗。
## 授權

本專案採用 [PolyForm Noncommercial License 1.0.0](LICENSE)。允許非商業用途的使用、修改與散布；商業用途需另行取得作者許可。

## 致謝

介面與功能規格來自 [`NousResearch/hermes-agent`](https://github.com/NousResearch/hermes-agent) 的 `apps/desktop`。本專案是獨立的 iOS 移植，不是官方發行版。
