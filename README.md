# Hermes for iOS

把 [Hermes](https://github.com/NousResearch/hermes-agent) 桌面版（Electron + React）的功能移植到 iPhone 與 iPad 的原生 App。SwiftUI 重寫，沒有第三方相依，介面依 iOS 的使用直覺重新配置：底部五分頁、推入式導覽、下滑刷新、左滑動作、長按選單，桌面版的浮動面板一律改成 sheet。

![對話](docs/screenshots/chat-streamed.png)

## 功能

| 分頁 | 內容 |
|---|---|
| **對話** | 串流回覆、Markdown 與程式碼區塊、思考過程、工具呼叫列、核准卡、澄清卡、模型選擇、工作狀態、預覽面板 |
| **記錄** | 對話列表（搜尋、篩選、置頂、未讀、左滑動作）、對話詳情、外部對話匯入（Claude Code / Codex）、對話項目面板 |
| **檔案** | 工作區專案樹與檔案預覽、變更審查（未提交／分支／上一輪、樹狀與清單、暫存、捨棄、差異）、終端逐字稿、素材庫 |
| **能力** | 技能、工具集、MCP 伺服器、代理（人格與 SOUL）、連接器、外掛、技能市集 |
| **自動化** | 例程（列表／詳情／執行記錄／編輯器／範本）、訊息平台、Webhooks、收件匣、記憶圖譜、指令中心 |
| **設定** | 連線、供應商（OAuth／金鑰／自訂端點）、外觀、模型、語音、記憶、委派、外掛、用量、進階、診斷、關於 |

<table>
<tr>
<td><img src="docs/screenshots/sessions-list.png" width="260"></td>
<td><img src="docs/screenshots/files-變更.png" width="260"></td>
<td><img src="docs/screenshots/capability-routines.png" width="260"></td>
</tr>
<tr>
<td><img src="docs/screenshots/capability-skills.png" width="260"></td>
<td><img src="docs/screenshots/capability-connectors.png" width="260"></td>
<td><img src="docs/screenshots/settings-model.png" width="260"></td>
</tr>
</table>

## 需求

- Xcode 27 以上（以 27.2 建置）
- iOS 17.0 以上
- 無 Swift Package，無 CocoaPods

## 建置與執行

```sh
DEVICE="iPhone 17" sh scripts/build.sh   # 建置到模擬器，只印錯誤與結果
open HermesIOS.xcodeproj                 # 或直接在 Xcode 執行
```

實機需要先用你的 Apple ID 簽章（Xcode → Settings → Accounts），詳見〈打包 IPA〉。

## 連線

App 需要一台執行中的 Hermes 閘道器。首次啟動會停在連線畫面。

### 對外服務的閘道器（需要登入）

```
https://your-host.example.com
```

`/api/status` 回報 `auth_required: true` 時，連線畫面只提供「登入」：系統會用 `ASWebAuthenticationSession` 開該伺服器的登入頁，你在那裡輸入帳號密碼，完成後自動回到 App。

實作的是閘道器的 **native PKCE** 流程（RFC 8252）：

1. App 產生 `code_verifier`，算出 `S256` challenge，並在本機 `127.0.0.1` 開一個臨時 HTTP 監聽器。
2. 開 `GET {base}/auth/native/authorize?provider=basic&code_challenge=…&code_challenge_method=S256&redirect_uri=http://127.0.0.1:<port>/callback&state=…`。
3. 你在登入頁完成登入，閘道把一次性授權碼導回本機監聽器。
4. `POST /auth/native/token {code, code_verifier}` 換取 `access_token` / `refresh_token`，存進 Keychain。
5. 之後 REST 一律帶 `Authorization: Bearer`；WebSocket 因為無法帶自訂標頭，連線前先 `POST /api/auth/ws-ticket` 換一次性票證，再以 `?ticket=` 升級。

> 閘道器只接受 **loopback** 重導向（`http://127.0.0.1:port/…`），不接受自訂 scheme，所以 App 才需要那個臨時監聽器。

### 同機或帶部署權杖的閘道器

把位址與權杖填進連線畫面即可（權杖放在 `Authorization: Bearer` 與 `X-Hermes-Session-Token`，閘道器讀的是這兩個，不是 `X-Api-Key`）。

注意：`hermes desktop` / `hermes gateway run` 預設只綁 `127.0.0.1`，且對 `/api/sessions`、`/api/skills`、`/api/config` 等端點要求只能由 `~/.hermes/gateway.sock` 鑄造的一次性原生票證——手機拿不到。要讓手機連，請開 **Web Access**（`webapp.host: 0.0.0.0`）並用該部署的登入或權杖。

## 驗證

`scripts/mock-gateway.py` 是一台假閘道器：酬載形狀對照 `hermes_cli/web_routers/*` 與 `apps/shared/src/gateway-contract.generated.ts`，狀態會真的改變（切換、改名、刪除都活得過一次刷新），未知路徑回 404 並記在 log。

```sh
python3 scripts/mock-gateway.py              # 127.0.0.1:8787
MOCK_AUTH=1 MOCK_PORT=8799 python3 scripts/mock-gateway.py   # 需要登入的版本

scripts/verify-ui.sh                         # 跑 UI 測試並匯出每個畫面的截圖
DEVICE="iPad mini (A20 Pro)" scripts/verify-ui.sh
```

`HermesIOSUITests` 會實際啟動 App、連上假閘道器、點過每個分頁與 drill-down，並驗證串流回覆、核准卡、澄清卡、對話詳情與檔案四段。假閘道器認得幾個提示詞：送「核准」會發核准請求，「事件核准」走 canonical 事件形式，「澄清」發澄清問題，「失敗」讓該輪以錯誤結束。

## 打包 IPA

```sh
sh scripts/build-ipa.sh                      # 自動偵測 Xcode 已知的簽章團隊
TEAM=ABCDE12345 BUNDLE_ID=com.you.hermesios sh scripts/build-ipa.sh
```

有簽章身分時會封存並匯出可安裝的 IPA；沒有時仍會產出未簽章 IPA（`build/HermesIOS-unsigned.ipa`），需要再用 Xcode、Sideloadly 或 AltStore 以你自己的 Apple ID 重簽。iOS 不會安裝未簽章的 App。

## 結構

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
scripts/          build.sh、build-ipa.sh、mock-gateway.py、verify-ui.sh
docs/             inventory（桌面版畫面盤點）、移植契約、截圖
```

## 已知限制

- 登入目前支援 `basic`（帳號密碼）提供者；`auth_providers` 若只有 OAuth 供應商，會停在登入頁而無法完成。
- 技能市集讀 `https://nousresearch.github.io/hermes-agent/docs/api/*.json`，其中 `skills.json` 約 68 MB，尚未分頁或串流載入，慢網路上會停在空狀態。
- 手機無法託管 PTY，終端分頁是代理執行過的指令的唯讀逐字稿。
- 素材庫在裝置上掃描最近 8 場對話的產出（桌面版掃 30 場）。
- 桌面專屬的浮動 HUD、寵物、鍵盤快捷鍵、Quick Entry 小視窗沒有移植。
- 免費 Apple ID 簽章的 App 七天後失效，需重裝。

## 致謝

介面與功能規格來自 [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) 的 `apps/desktop`。本專案是獨立的 iOS 移植，不是官方發行版。
