<p align="center">
  <img src="docs/assets/hero.svg" alt="Tokenisle：住在 Mac 瀏海裡的學習計時器與 AI 用量監控" width="100%">
</p>

<p align="center">
  <a href="https://nervousxixi.github.io/Tokenisle/"><b>官網</b></a> ·
  <a href="#下載"><b>下載</b></a> ·
  <a href="#建置與執行"><b>建置</b></a> ·
  <a href="#隱私"><b>隱私</b></a> ·
  <a href="README.md">English</a> | <a href="README.zh-CN.md">简体中文</a> | 繁體中文
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white">
  <img alt="Swift 5.10" src="https://img.shields.io/badge/Swift-5.10-F05138?logo=swift&logoColor=white">
  <img alt="零依賴" src="https://img.shields.io/badge/dependencies-0-4fd1ff">
  <img alt="零遙測" src="https://img.shields.io/badge/telemetry-none-8b5cf6">
  <a href="LICENSE"><img alt="MIT 授權" src="https://img.shields.io/badge/license-MIT-lightgrey"></a>
</p>

<p align="center">
  <img src="docs/assets/demo.gif" alt="專注島從小膠囊展開成專注卡片，再收回去" width="600">
</p>

**Tokenisle** 是一款原生 macOS 應用程式，把學習計時器（番茄鐘 + 正計時）和 AI 用量監控放進瀏海區域的專注島、選單列和螢幕邊緣面板。純 Swift 開發，零第三方依賴，零遙測。

> **免責聲明**：Tokenisle 為獨立專案，與 Apple、Anthropic、Google、OpenAI、Muse、xAI、Cursor 均無關聯，也未獲其背書。AI 用量監控會讀取其他 App 已存在你 Mac 上的登入資訊，並呼叫未公開的介面，隨時可能變動或失效。開啟前請自行確認是否符合各服務的條款。

完整的功能說明、權限與隱私細節請見 [English README](README.md)；這裡是重點整理。

## 亮點

<table>
  <tr>
    <td width="50%" valign="top">
      <img src="docs/assets/timer-zht.png" alt="專注圓環：45 分鐘的一段還剩 26:00">
      <h3>轉一下圓環，開始專注。</h3>
      番茄鐘或正計時，直接拖動圓環設定時長。圓環下方有快捷時長，也能像「時鐘」App 一樣用滾輪選 1 秒到 5 小時的任意時長，每段專注都能加上標籤。
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/usage-zht.png" alt="Claude、Antigravity、Gemini、ChatGPT、Muse 的用量卡片">
      <h3>額度用完之前，先看見。</h3>
      Claude、Antigravity、Gemini、ChatGPT、Muse 的 5 小時與每週額度並排顯示。快用完時卡片會先變橘、再變紅。
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <p align="center"><img src="docs/assets/dock.png" alt="螢幕邊緣面板" height="300">&nbsp;&nbsp;<img src="docs/assets/detail-zht.png" alt="Claude 詳細資料卡片" width="260"></p>
      <h3>不礙事，隨手可及。</h3>
      停靠在螢幕左側或右側的玻璃面板，平時收成一條細線，滑鼠靠近就滑出來；移到圓環上就能看到詳細數字。
    </td>
    <td width="50%" valign="top">
      <img src="docs/assets/ledger.jpg" alt="Token 帳本：總量、費用、即時速度與活動熱力圖">
      <h3>每一個 token，都有記錄。</h3>
      Token 帳本讀取本機 Claude Code、Codex、Antigravity 的工作階段記錄（只讀模型名稱和 token 數，從不讀對話內容），顯示總量、等值 API 費用、即時速度和整年的活動。
    </td>
  </tr>
</table>

## 特色功能

- **專注島 / 瀏海**：自動辨識 OLED 挖孔螢幕（懸浮膠囊）、傳統瀏海（貼頂輪廓）和沒有挖孔的外接螢幕（24pt 貼頂迷你膠囊）。收起時跟系統的音樂島一樣，是相機外面一顆純黑膠囊，專注進度以一圈細線描在外側。播放音樂或使用相機時，會自動讓位到系統島旁邊。
- **單擊展開**：可選擇單擊直接打開完整面板，或先打開快捷小卡；也支援滑鼠停留展開、右鍵 / 長按選單和全域快捷鍵（⌃⌥P 開始／暫停、⌃⌥L 開關專注島）。
- **學習計時與記錄**：番茄鐘和正計時使用單調時鐘，改系統時間也不會跳；電腦睡眠時自動暫停，結束 App 會保留暫停進度。內建學習標籤和歷史統計（今日 / 近 7 天 / 全部）。
- **AI 用量監控**：Claude、Antigravity（`agy`）、Gemini、ChatGPT、Muse 五個平台，卡片可拖動排序，可依平台設定警示門檻。Claude 另有 claude.ai 備用來源，Anthropic 介面被限流或登入過期時改從 claude.ai 讀取。
- **Token 帳本**：統計 Claude Code、Codex、Antigravity 的 token 用量、等值 API 費用、快取命中率和每日活動熱力圖。
- **多語言**：跟隨系統、简体中文、繁體中文、English 等，可即時切換。

## 下載

1. 在 [Releases](https://github.com/nervousxixi/Tokenisle/releases/latest) 下載 `Tokenisle-<版本>-macOS.zip`（或永遠指向最新版的 [Tokenisle-macOS.zip](https://github.com/nervousxixi/Tokenisle/releases/latest/download/Tokenisle-macOS.zip)），解壓縮後把 **Tokenisle.app** 拖進「應用程式」。
2. 這個 App 沒有經過 Apple 公證（只有臨時簽名），第一次打開時 macOS 會說無法檢查它是否含有惡意軟體，按「完成」。
3. 打開「系統設定 › 隱私權與安全性」，捲到「安全性」，在「已阻擋 Tokenisle」旁按「強制打開」，輸入密碼確認。之後就能正常打開。
   - macOS 14 也可以在 Finder 裡按住 Control 點 App，選「打開」，再按「打開」。
   - 或在終端機執行：`xattr -dr com.apple.quarantine /Applications/Tokenisle.app`
4. Tokenisle 在選單列和瀏海裡，不會出現在 Dock。

下載版是預設建置（五個平台，不含 Grok Bot）。想自己編譯，請看下面。

## 建置與執行

需要 macOS 14 或更新版本，以及 Swift 5.10（Xcode 15.3 或命令列工具）。建置時不需要網路。

```bash
git clone https://github.com/nervousxixi/Tokenisle.git && cd Tokenisle
swift run TokenisleTestRunner   # 選用：執行自我測試
bash scripts/build_app.sh        # 建置 build/Tokenisle.app
open build/Tokenisle.app
```

> 建置包含 Claude、Antigravity、Gemini、ChatGPT、Muse 與 Grok Bot 六個平台；全新安裝時 Grok Bot 預設關閉，可在「設定 › AI 用量」中開啟。

## 隱私

- **沒有遙測**：沒有統計分析、沒有當機回報，也沒有自己的伺服器。
- **資料只留在本機**：學習記錄和設定都是 `~/Library/Application Support/Tokenisle/` 裡的 JSON 檔。
- **登入資訊只讀不改**：只會送到它所屬的服務。Token 帳本只保留模型名稱、時間和數量，從不讀取訊息內容。
- **關掉就是真的關掉**：關閉 AI 用量模組後，所有請求、輪詢和鑰匙圈讀取都會停止。全新安裝時這個模組預設開啟。

## 授權條款

[MIT License](LICENSE) © 2026 Nervousxixi
