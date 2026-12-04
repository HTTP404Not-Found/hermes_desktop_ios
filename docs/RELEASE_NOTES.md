# Hermes for iOS 1.0

把 Hermes desktop 移植到 iPhone 與 iPad 的第一個版本。

## 內容

- **對話**：串流回覆、Markdown 與程式碼區塊、思考過程、工具呼叫列、核准卡、澄清卡、模型選擇、工作狀態
- **記錄**：對話列表與篩選、對話詳情、外部對話匯入、對話項目面板
- **檔案**：專案樹與檔案預覽、變更審查（範圍／樹狀清單／暫存／捨棄／差異）、終端逐字稿、素材庫
- **能力**：技能、工具集、MCP 伺服器、代理、連接器、外掛、技能市集
- **自動化**：例程（含範本與執行記錄）、訊息平台、Webhooks、收件匣、記憶圖譜、指令中心
- **設定**：連線、供應商、外觀、模型、語音、記憶、委派、外掛、用量、進階、診斷、關於
- **連線**：公開閘道器的 native PKCE 登入（系統瀏覽器登入、loopback 回呼、權杖存 Keychain）、部署權杖、同機免憑證

## 這次重新上傳修掉

- **可以登出了**：設定 → 連線 → 帳號，新增登入身分顯示與「登出」。原本登入後沒有任何出口，只能刪 App。

- **布林值相容**：閘道器把 `hidden` / `pinned` / `archived` 等旗標送成 `0` / `1` 時，原本整份回應解析失敗（對話列表全空）。全 App 55 個旗標欄位現在接受 `true` / `1` / `"true"` / null。
- **工作階段被拒時回到登入**：scoped 端點回 401 原本只顯示「API 金鑰無效」，現在會清掉失效權杖並回到登入畫面，提示重新登入。

## 登入相關修正

這一版修掉三個會讓連線直接失敗的問題：

- **裸網域改用 HTTPS**：輸入 `hermes.example.com` 原本會補成 `http://`，被 iOS 的 App Transport Security 拒絕。本機與私有網段仍用 HTTP。
- **授權網址完整百分比編碼**：`redirect_uri=http://127.0.0.1:…` 的字面會被 openresty 之類的代理判定為 SSRF 而回 403，編碼後可正常取得登入頁。
- **ATS 失敗訊息改為可讀說明**，不再顯示原始英文錯誤。

實測：以裸網域對真實閘道器（HTTPS + openresty）開啟登入頁，帳號密碼表單正常載入。

## 安裝

附件 `HermesIOS-unsigned.ipa` **未經簽章**，iOS 不會直接安裝。用下列任一方式：

1. **Xcode**：開啟專案，選你的 Team（免費 Apple ID 即可），接上 iPhone 後 Run。
2. **重簽**：把 IPA 交給 Sideloadly 或 AltStore，用你自己的 Apple ID 重簽後安裝。
3. **自己建置**：`sh scripts/build-ipa.sh`（有簽章身分時會直接產出可安裝的 IPA）。

需求：iOS 17.0 以上。

## 驗證

- 建置：`scripts/build.sh`（Xcode 27.2，0 錯誤）
- 端對端：`scripts/verify-ui.sh` 對 `scripts/mock-gateway.py` 跑 8 項 UI 測試，涵蓋每個分頁、串流回覆、核准與澄清、對話詳情、檔案四段
- 介面：iPhone 17 與 iPad mini 皆確認可正常排版
- 登入：對真實閘道器確認登入頁可載入；權杖交換與 socket 票證以腳本對假閘道器驗證（含授權碼重播會被拒）

## 已知限制

- 登入支援 `basic`（帳號密碼）提供者；只有 OAuth 供應商的部署尚未支援。
- 技能市集的目錄檔（`skills.json` 約 68 MB）尚未分頁載入。
- 終端分頁是代理執行過的指令的唯讀逐字稿（手機無法託管 PTY）。
- 素材庫掃描最近 8 場對話（桌面版為 30 場）。
- 桌面專屬的浮動 HUD、寵物、鍵盤快捷鍵、Quick Entry 沒有移植。
- 尚未選擇授權條款。

## 致謝

介面與功能規格來自 [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) 的 `apps/desktop`；本專案是獨立的 iOS 移植，不是官方發行版。
