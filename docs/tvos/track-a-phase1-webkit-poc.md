# Track A Phase 1：暫停擴充紀錄

2026-12-02，分支 `feature/tvos-phase0-mpv-validation`。依最新要求，本輪優先播放器，保留 `experiments/WebKitRuntimePoC/` 全部原始碼、生成工程與本地 build 結果，不繼續擴充或整合。

獨立工程位於 `experiments/WebKitRuntimePoC/project.yml`，Objective-C/UIKit source 在 `Sources/`；不依賴 MPVKit、不 import/link WebKit，不加入私有 Entitlements 或 WebCore shim。已撰寫 probes 1–5 與狀態／日誌介面；6–7 尚未實作。

| 項目 | 現有證據 |
|---|---|
| Simulator arm64 Debug build | 初版 BUILD SUCCEEDED，`.validation/build-simulator.log` |
| generic device arm64 Debug build | 初版 BUILD SUCCEEDED，`.validation/build-device.log` |
| Framework loading／classes／WebView init／HTTPS／JS | 執行 Pending，不能由編譯成功推論 |
| UserScript／ScriptMessageHandler | Not Started |
| Apple TV 真機 | Pending |
| MPV／Kazumi 整合 | 未進行 |

來源中仍有 build 之後的 metadata／狀態微調，最終版需重新 build。執行途中自動核准審查發生逾時／用量限制，沒有可靠的 Simulator 成功輸出；未將工具限制寫作 WebKit Runtime 的技術失敗。

目前僅保留工作成果與完整既有錯誤／build log，不做 Cookie、localStorage、Fetch/XHR、CAPTCHA 或串流擷取。恢復時仍需遵守最初 framework／WebView 建立失敗即停止的門檻；本輪不再執行。
