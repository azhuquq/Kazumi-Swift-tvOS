# WebKit Runtime 研究 PoC

獨立 Objective-C / UIKit tvOS 工程；沒有任何 MPVKit、Kazumi 或第三方 package 依賴。自行撰寫 Runtime 橋接，不複製 Orbrisa 程式碼。此實驗使用 tvOS 非公開 WebKit 能力，不作 App Store 發布。

## 本輪範圍

依序探測 Framework、三個 Runtime 類別、WebView 建立及加入視圖樹、HTTPS 導航回呼、固定 JavaScript 回傳值與 DOM 讀寫。UI 顯示 Not Started / Running / Passed / Failed / Blocked。所有呼叫在主執行緒；已安裝的方法簽名不符合預期就停止；導航與 JS 均有逾時。

Framework 或 WebView 建立失敗時停止相關後續測試，不加入系統 shim、私有 entitlements、儲存設定或媒體 workaround。HTTPS 使用 `https://example.com/`，沒有關閉 TLS 驗證或放寬 ATS；此端點不是我們控制的服務，因此服務／網路失敗必須與 Runtime 失敗分開解讀。JS 使用本地固定字串與自行建立 DOM 節點，不依賴網站特定腳本。

UserScript 和 ScriptMessageHandler 目前顯示 Not Started，須先評估前五項的執行證據；若前置失敗則 Blocked。本輪沒有 Cookie、持久 localStorage、Fetch/XHR、CAPTCHA 或串流擷取。

## 建置

從 repository root：

```sh
xcodegen generate --spec experiments/WebKitRuntimePoC/project.yml --project experiments/WebKitRuntimePoC
xcodebuild build -project experiments/WebKitRuntimePoC/WebKitRuntimePoC.xcodeproj \
  -scheme WebKitRuntimePoC -configuration Debug -destination 'generic/platform=tvOS Simulator' \
  -derivedDataPath experiments/WebKitRuntimePoC/.validation/DerivedData-simulator \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
xcodebuild build -project experiments/WebKitRuntimePoC/WebKitRuntimePoC.xcodeproj \
  -scheme WebKitRuntimePoC -configuration Debug -destination 'generic/platform=tvOS' \
  -derivedDataPath experiments/WebKitRuntimePoC/.validation/DerivedData-device \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

XcodeGen 生成工程、Info.plist、build、完整 console 和結果留在 `.validation/` 或忽略的 `.xcodeproj/`。未指定開發 Team，沒有 Entitlements，也不編譯期 import/link WebKit。

啟動 App 自動執行一次。stdout 前綴為 `WEBKIT_PROBE_LOG` 和 `WEBKIT_PROBE_RESULT`；完成時另寫入 App Caches 的 `webkit-probe-result.json`。只記錄假測試資料，不接觸使用者 Cookie。

真機結果為 Pending；Device SDK build 不是 Apple TV 實測。報告見 [Track A Phase 1](../../docs/tvos/track-a-phase1-webkit-poc.md)。
