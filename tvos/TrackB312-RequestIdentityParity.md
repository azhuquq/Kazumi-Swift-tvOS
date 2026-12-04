# B3.12 — AGE Request Identity Parity

日期：2026-12-04（Asia/Singapore）。分支 `feature/tvos-js-source-runtime`，HEAD `a2c028c8207b1ea619c0f2d583bfce06919194ce`；未 Commit / Push。

本輪只修復 Request Identity。**沒有發送真實 AGE POST、下載或執行新的遠端 JS/WASM；不能宣稱 AGE 已取得媒體 URL 或成功播放。** B3.11 的未提交程式、測試及報告完整保留。

## 修改範圍

| 檔案 | B3.12 增量 |
|---|---|
| [TVAGEAdapter.swift](KazumiTVMPVProbe/Application/JavaScript/TVAGEAdapter.swift:167) | 新增共用 AGERequestIdentity；替換固定 UUID variant、固定 Flags 及 params 中固定的 wap/ios |
| [TVJavaScriptRuntimeTests.swift](KazumiTVSourceTests/TVJavaScriptRuntimeTests.swift:291) | 在既有檔案追加 6 個 Identity 測試；既有測試內容不變 |
| `TrackB312-RequestIdentityParity.md` | 本報告 |

本地日誌：`tvos/.validation/b3-12/`，維持 Git ignore，未 staging。沒有修改 Runtime、Network Bridge、工程、依賴或原有 B3.11 報告。`git diff` 仍會包含先前 B3.11 的累積修改；上述清單描述本輪增量。

## UUID 原版對照與修復

參考網站原始 `A15.js` L1 的 `generateUuid`；B3.9 靜態可讀派生 [A15-static-readable.txt](.validation/b3-9/A15-static-readable.txt:1922) L1922–1929。不是執行下載腳本取得的結果。

| 項目 | 網站 | B3.11 狀態 | B3.12 |
|---|---|---|---|
| 格式 | `xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx` | 相同外觀 | 使用同一模板 |
| Version | 固定 4 | 固定 4 | 固定 4，不消耗該位置的 random nibble |
| Variant | `(r & 3) | 8` | 固定 a | 同一 mask，可產生 8/9/a/b |
| 大小寫 | `toString(16)` 小寫 | 小寫 | 小寫 |
| 隨機來源 | Math.random 產生 nibble | 系統隨機 bytes | 保留系統安全隨機來源；不退回 Math.random |

預設路徑透過既有 `crypto.getRandomValues(new Uint8Array(16))` 取得 Native 系統隨機 bytes，再依高/低 nibble 提供模板替換所需的 31 個值。`uuid(nextNibble)` 可注入純 JS nibble supplier，供受控邊界測試使用；正式呼叫不注入。

Variant 的四種結果：

| `r & 3` | 結果 |
|---:|---|
| 0 | 8 |
| 1 | 9 |
| 2 | a |
| 3 | b |

測試逐一注入 r=0…15，確定高位被 mask，並驗證四種結果；不是反覆生成隨機 UUID 猜測覆蓋率。另有遞增 nibble 向量，確定模板消耗順序、31 次呼叫、version、hyphen 位置及小寫 hex。預設安全亂數路徑只做一次形狀驗證，不作統計分布承諾。

## UA Flags 對照

網站 P2 的原始規則：[A05-inline-02.js](.validation/b3-9/A05-inline-02.js:4) L4–5：

```javascript
Isios = navigator.userAgent.match(/iPad|iPhone|iPod/i) != null;
Iswap = navigator.userAgent.match(/iPad|iPhone|Android|Linux|iPod|SymbianOS|Windows Phone/i) != null;
```

B3.12 使用同一正則的 `.test`，沒有 g flag，判斷語義相同；不根據 `navigator.platform` 或產品名稱猜平台。

唯一輸入為 `navigator.userAgent`。現有 Browser Bootstrap 的 navigator 值來自固定的 `TVBrowserEnvironment.userAgent`；Native request 的實際 User-Agent 也由相同 environment 值設定。新邏輯沒有另外讀插件 UA、隨機選 UA 或在階段間更換 UA。[TVBrowserBootstrap.swift](KazumiTVMPVProbe/Application/JavaScript/TVBrowserBootstrap.swift:47)、[TVJavaScriptRuntime.swift](KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptRuntime.swift:202)。兩個檔案均未修改。

Adapter 在載入 pinned asset 前計算 identity，把 boolean 寫入 `Isios/Iswap`，同一次計算的字串值交給 Request JSON 的 `wap/ios`。

| 合成 UA | Isios | Iswap | ios | wap | 結果 |
|---|---|---|---|---|---|
| macOS Desktop | false | false | `'0'` | `'0'` | PASS |
| Windows Desktop | false | false | `'0'` | `'0'` | PASS |
| iPhone | true | true | `'1'` | `'1'` | PASS |
| iPad | true | true | `'1'` | `'1'` | PASS |
| Android Mobile | false | true | `'0'` | `'1'` | PASS |
| Linux Desktop | false | true | `'0'` | `'1'` | PASS |
| iPad 使用不含 iPad token 的 Macintosh Desktop UA | false | false | `'0'` | `'0'` | PASS |
| 小寫 ipod | true | true | `'1'` | `'1'` | PASS |
| Windows Phone | false | true | `'0'` | `'1'` | PASS |
| SymbianOS | false | true | `'0'` | `'1'` | PASS |

特例保持原樣：Linux Desktop 也命中 Iswap；不含 iPad token 的 Macintosh UA 不會被推定為 iPad；大小寫不敏感。這些都依網站實際 regex，沒有改成自行設計的 mobile detector。

## JSON 與 Sign 保護

Request JSON 明確保持欄位順序：

```text
url → wap → ios → host → referer → time
```

`wap/ios` 為 String `'0'` 或 `'1'`，globals Isios/Iswap 則為 boolean。測試對全部 10 組 UA 執行正式 adapter orchestration，捕捉合成 hxm_aesencrypt 的實參，驗證原始 JSON 文字、Object.keys 與每個 value 的 typeof；只有預期的 flag 值隨 UA 改變。

Sign material 仍為：

```text
Host + " | " + uuid + " | " + Time + " | " + Version + " | " + uppercase Params
```

同一合成測試驗證欄位順序、空格、分隔符及 uppercase Params。正式 Sign 拼接、加密函數與 uppercase 程式碼未修改。UUID/flags 改變可自然改變 Sign 的輸入值；這不代表修改簽章算法或 HTTP Header 建構。

另有 URLProtocol 攔截的 Native GET fixture，實際讀取 URLRequest 的 User-Agent，與 navigator 及 Flags 對照，涵蓋上述 10 組 UA。沒有 DNS/遠端 AGE 請求；正式 HTTP Header 處理程式未修改。

## 測試與編譯結果

**54 tests，0 failures，TEST SUCCEEDED。**

| Suite | 數量 | 結果 |
|---|---:|---|
| TVJavaScriptRuntimeTests | 23：原有 17 + 本輪 6 | PASS |
| TVCommonParserTests | 7 | PASS |
| TVJavaScriptNetworkTests | 8 | PASS |
| TVSourceCompatibilityTests | 16 | PASS |

新增測試：

1. `testAGEUUIDAllVariantNibbleBoundaries`：16 個確定 nibble、四種 variant、version/格式/小寫/hyphen。
2. `testAGEUUIDFormatUsesOriginalNibbleOrder`：固定向量及 31 次 nibble 消耗。
3. `testAGEUUIDDefaultSecureSourceShape`：正式安全亂數路徑形狀。
4. `testAGEUAFlagsMatchOriginalPageRules`：10 組 UA 及 boolean/string 區分。
5. `testAGEProductionRequestIdentityJSONAndSignOrder`：正式 adapter 的 Flags、Request JSON、型別與 Sign material。
6. `testAGEFlagsUseActualTransportUserAgent`：Native URLRequest 與 navigator/Flags 一致。

B3.11 的解密輸入原樣傳遞、返回型別、JSON/payload、Go rejection、單次解密、安全診斷與合成 Code 6 orchestration 測試全部再次通過。測試使用既有合成邊界及空 WASM module，不執行 AGE 真實資產，不驗證真實伺服器協議成功。

| 驗收 | 結果 | 日誌（相對 tvos/） |
|---|---|---|
| 受控 XCTest | **TEST SUCCEEDED，54/54** | `.validation/b3-12/controlled-tests.txt` |
| Simulator SDK arm64 | **BUILD SUCCEEDED** | `.validation/b3-12/simulator-build.txt` |
| Device SDK arm64 | **BUILD SUCCEEDED** | `.validation/b3-12/device-build.txt` |
| Git / 檔案保護 | PASS | `.validation/b3-12/protection-check.json` |
| 真實 AGE 解析/播放、Apple TV 真機 | NOT TESTED | 本輪沒有真實 AGE POST 或真機部署 |

環境：Xcode 27.2（27B52）、tvOS 27.2 Simulator。XCTest result bundle：`tvos/.validation/DerivedData-b3-4/Logs/Test/Test-KazumiTVSourceTests-2026.12.04_11-10-59-+0800.xcresult`。

實際命令（輸出導向上述本地日誌）：

```sh
xcodebuild test -project tvos/KazumiTV.xcodeproj -scheme KazumiTVSourceTests \
  -destination 'platform=tvOS Simulator,id=594537D4-94B9-4AD8-90E3-38BAD9651D5B' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages \
  -skipPackageUpdates -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
  -derivedDataPath tvos/.validation/DerivedData-b3-4 \
  -only-testing:KazumiTVSourceTests/TVJavaScriptRuntimeTests \
  -only-testing:KazumiTVSourceTests/TVCommonParserTests \
  -only-testing:KazumiTVSourceTests/TVJavaScriptNetworkTests \
  -only-testing:KazumiTVSourceTests/TVSourceCompatibilityTests \
  -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES

xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages \
  -skipPackageUpdates -disableAutomaticPackageResolution -onlyUsePackageVersionsFromResolvedFile \
  -derivedDataPath tvos/.validation/DerivedData-b3-4 \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

Device build 同一 build 命令，destination 為 `generic/platform=tvOS`，derivedDataPath 為 `tvos/.validation/DerivedData-b3-1-device`。沒有 XcodeGen、套件更新或專案簽署設定修改。Simulator Backlight XPC 訊息和既有 AppIntents metadata skipped 警告未造成失敗。

## 工作區保護與未解決事項

開始時有兩個 B3.11 dirty Swift 檔案及 49 個 untracked 檔案。497 個既有 tracked/untracked/本地 B3.9 研究資產已建立 SHA-256 基線；結束時只有兩個允許的 Swift 檔案變更。除去本輪明列的 identity 替換後，Adapter 可重建出與 B3.11 基線完全相同的 SHA；既有測試前綴也與 B3.11 基線完全相同。

因此 B3.11 解密契約、Go 邏輯、hxm 呼叫、MD5/Key/IV、protobuf、Sign 拼接、HTTP Headers/Cookie/Referer、WASM 資產皆未改；MPV/AVKit/iOS/Catalyst/正式 Router/工程/套件鎖檔未改。45 個未追蹤 AVKit 診斷文件及既有報告完整保留。本輪只追加本報告與本地忽略追蹤驗收輸出，index 仍空，`git diff --check` 通過。

原版 `/Users/azhu/Developer/Kazumi` 保持乾淨，HEAD `66caffa212ef152f6420c869bca9aaefc17c3b3c`；沒有修改或執行原版 App。

尚未確認：修正 identity 後真實 AGE Code 6 是否改變、是否能解出有效 media JSON、最終媒體及播放是否成功。HTTP browser context、Cookie、Code 7、type/player 分流等其餘 B3.10 問題不在本輪範圍；不能因為本輪 fixture 通過就宣稱它們已修復。下一輪需另行授權真實協議驗證；本輪到此停止。
