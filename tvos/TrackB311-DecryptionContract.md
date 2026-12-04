# B3.11 — AGE Decryption Contract & Diagnostics

日期：2026-12-04（Asia/Singapore）。分支 `feature/tvos-js-source-runtime`，開始/結束 HEAD 均為 `a2c028c8207b1ea619c0f2d583bfce06919194ce`。本輪未 Commit / Push。

**本輪完成解密契約、錯誤傳播及受控測試，不代表 AGE 已取得媒體 URL 或可以播放。** 沒有發送真實 AGE POST，沒有下載或執行新的遠端 JavaScript/WASM。Code 6 的真實內層空字串根因仍然 UNKNOWN。

## 修改檔案

| 檔案 | 修改 |
|---|---|
| [TVAGEAdapter.swift](KazumiTVMPVProbe/Application/JavaScript/TVAGEAdapter.swift) | 新增共用 AGEProtocolContract、FailureReason / ContractFailure、Native 結果與安全診斷邊界；移除正式流程的 round-trip |
| [TVJavaScriptRuntimeTests.swift](KazumiTVSourceTests/TVJavaScriptRuntimeTests.swift) | 在既有 XCTest 檔案新增 10 個 AGE 測試方法，涵蓋多組合成輸入/返回值與正式 orchestration |
| `TrackB311-DecryptionContract.md` | 本報告 |

`TVJavaScriptRuntime.swift` **沒有修改**：現有 evaluate、Promise 完成、取消與 Native task/context 清理已足以承接分類結果。沒有修改 XcodeGen、生成工程、Package.resolved 或新增套件。使用既有工程和測試 Target。

本地驗收日誌位於忽略追蹤的 `tvos/.validation/b3-11/`，沒有加入 staging。

## 原始問題與修復

### 解密契約

原先把 `hxm_aesdecrypt(clear)` 的結果直接交給 JSON.parse，多種錯誤都落在大階段 catch，不能區分函數未註冊、呼叫異常、空字串、Promise、非字串或 JSON/payload 錯誤。

現在正式 Adapter 與合成測試共用 `AGEProtocolContract.decryptPayload`：

1. 取得 `hxm_aesdecrypt` 並確認為 function。
2. 確認外層 AES 的 `clear` 是 primitive String；不做 trim、Hex/Base64/URL decode、大小寫轉換或 String 強制轉型。
3. 同步且只呼叫一次；不 await 解密返回值。以未綁定 receiver 的函數呼叫保留原先的 `this` 語義；strict-mode fixture 會檢查 `this === undefined`。
4. 分別辨識 String、empty String、null、undefined、Promise、Number、Object/boxed String。Promise 被拒絕為契約錯誤；只掛 rejection handler 防止未處理 rejection，不採用其非同步結果。
5. JSON.parse 有獨立錯誤分類；JSON 根值必須是非 null、非 Array 的 Object。
6. `info.url` 必須是 own property、primitive String 且長度非零。其他協議欄位保留，不在本輪臆造完整 schema。
7. 沿用原有 Code 6/10 URL 處理順序。Native 最後仍只接受 HTTP/HTTPS；無效媒體 URL 也有固定分類。

呼叫位置：[TVAGEAdapter.swift](KazumiTVMPVProbe/Application/JavaScript/TVAGEAdapter.swift:123) 的 `decryptPayload`；正式 protocol 由同檔 `adapter` 使用該方法。正常字串路徑沒有增加第二次解密、重新編碼或假成功結果。

### Go Runtime

原先 `go.run(instance).catch(()=>{})` 吞掉 rejection，後續可能報成函數未註冊、JSON 錯誤或等到 timeout。

現在維持以下執行順序：

```text
載入既有 pinned asset → 原有解包/Module/Instance
→ go.run(instance) → 檢查已註冊函數 → 原有請求及解密流程
```

`startGo` 觀察 `go.run` lifetime 的 resolve/reject，但**不等待 lifetime 結束後才執行加密**。`execute` 以 `Promise.race` 競速正式解析工作與 Go failure Promise：

- Module/Instance 或解包失敗分類為 `wasmInitializationFailed`。
- Go 呼叫同步拋錯、無有效 lifetime、或 Promise rejection 分類為 `goRuntimeFailed`。
- 若已觀察到 Go rejection，它優先於次生的 missing-function 症狀。
- Go 未失敗但函數未註冊，獨立分類為 function missing。
- Runtime 狀態使用 `notStarted / starting / started / completed / failed`，`started` 不代表已證明所有 Go 內部狀態就緒。

Go failure 能中止等待中的解析；結果返回後由既有 TVJavaScriptContext.finish 清理 task、callback 和 VM。沒有 sleep、重試、重寫 Go runtime 或修改 WASM。解析已結束並釋放 context 後，不追溯推翻已完成的結果。

### 診斷隔離

正式路徑已移除額外的 `hxm_aesdecrypt(hxm_aesencrypt(...))` round-trip，不假設 hxm 函數為純函數。合成 Code 6 orchestration 會斷言：hxm_encrypt 1 次、hxm_aesencrypt 2 次（Params/Sign）、hxm_aesdecrypt 1 次。

請求加密返回值也改為明確驗證字串，移除原先 `String(hxm_...)` 的強制轉型；沒有改動正常字串的 JSON 欄位順序、加密函數、uppercase 或簽章拼接算法。

Native `mediaURL(from:)` 只接受白名單 stage、failure reason、JS type、Runtime 狀態及有界長度作診斷。輸出只有階段、分類、Response Code、返回類型、null/undefined、長度、JSON parse 狀態和 Runtime 狀態。不傳遞 JS exception message 或明文/密文；Native JSON 解析錯誤也不反射原始內容到 UI。測試以固定 private-fixture-marker 驗證例外與任意診斷標籤不會被反射。

## 錯誤分類對照

| 分類 | 條件 | 合成驗證 |
|---|---|---|
| `wasmInitializationFailed` | 模組建立/解包階段失敗 | PASS：正式 adapter 收到無效空模組資料 |
| `goRuntimeFailed` | Go 啟動同步異常、無效 lifetime 或 rejection | PASS：同步 throw、立即 rejection、microtask rejection、與函數缺失競態 |
| `decryptFunctionMissing` | hxm_aesdecrypt 不存在或不是 function | PASS：缺函數與 Number |
| `decryptInputInvalid` | clear 不是 primitive String | PASS：null/undefined/Number/Object/boxed String，解密函數不應執行 |
| `decryptFunctionFailed` | 同步解密呼叫拋出例外 | PASS：例外內容不傳到 Native |
| `decryptReturnedEmpty` | 返回 primitive empty String | PASS |
| `decryptReturnedUnexpectedType` | null/undefined/Number/Object/boxed String | PASS：diagnostic.type/null/undefined 可區分 |
| `decryptReturnedPromise` | 返回 Promise | PASS：fulfilled/rejected Promise 都拒絕，不 await |
| `decryptedJSONInvalid` | 字串不是有效 JSON | PASS |
| `decryptedPayloadInvalid` | JSON root 為 null/Array/Number/String/Boolean | PASS |
| `mediaURLMissing` | info.url 缺失、空字串或非字串 | PASS |
| `mediaURLInvalid` | 解析完成後的 URL 不符合 Native HTTP/HTTPS 條件 | PASS：blob URL 被拒絕 |

另保留資產、請求、protobuf、外層 AES、簽章函數等階段的固定分類：`assetLoadFailed / requestFailed / protobufInvalid / outerDecryptionFailed / cryptoFunctionMissing / cryptoFunctionFailed / cryptoReturnedUnexpectedType / providerFailed`。這些分類不包含原始異常內容。不是每一種外部 HTTP/協議失敗都在本輪重測。

**null 與 undefined 不共用模糊日誌**：兩者同屬 unexpected type，但 `returnType`、`returnedNull`、`returnedUndefined` 分別保留。自訂 thenable/其他物件不被自動 await，仍按非字串拒絕；不是完整跨 realm Promise 兼容層。

## XCTest 結果

最後一次結果：**48 tests，0 failures，TEST SUCCEEDED**。新增 AGE 10 個 XCTest 方法包含多組 fixture；不是 48 個真實來源測試。

| Suite | 數量 | 結果 |
|---|---:|---|
| TVJavaScriptRuntimeTests | 17（含新增 10 個） | PASS |
| TVCommonParserTests | 7 | PASS |
| TVJavaScriptNetworkTests | 8 | PASS |
| TVSourceCompatibilityTests | 16 | PASS |

新增方法的主要證據：

- `testAGEDecryptPreservesExactInputAndCallsOnlyOnce`：原始空白/換行/零字元/編碼字樣不被轉換；正常 String/JSON/URL 被 Native 消費；不綁定 receiver。
- `testAGEDecryptReturnTypeClassification`：空字串、null、undefined、Promise、Number、Object、boxed String。
- `testAGEDecryptFunctionAndInputFailures`：缺函數、非函數、同步例外及非字串輸入。
- `testAGEJSONAndPayloadFailuresAreSeparate`：JSON 語法、根結構、缺失/錯誤 info.url 各自分類。
- `testAGEGoRejectionInterruptsPendingWorkWithoutAwaitingLifetime`：工作永不完成時仍可由 Go rejection 結束，不等待 timeout。
- `testAGEGoRejectionIsNotMisreportedAsMissingFunction`：rejection 與 missing-function 的競態分類。
- `testAGENormalCode6ProductionOrchestrationWithSyntheticBoundaries`：執行正式 adapter glue；驗證 asset→Go→fetch 順序、Code 6 material 的欄位順序、單次解密，以及沒有 round-trip。
- `testAGEWasmInstantiationFailureUsesContractClassification`、`testAGECryptoRejectsWrongReturnTypesWithoutStringCoercion`、`testAGENativeDiagnosticBoundaryDoesNotReflectUntrustedText`：初始化與安全邊界。

**正常 Code 6 fixture 的範圍**：只使用測試內的空 WASM module、假的 Go 註冊、假的 codec/protobuf/network 邊界和明確合成字串，驗證控制流與契約。沒有執行 AGE 遠端資產、沒有造出可宣稱真實解密成功的密鑰或密文，也沒有驗證伺服器接受該請求。既有標準 crypto fixture 沿用舊向量，沒有改 AES 算法或猜測密鑰。

Network/Common/來源回歸測試使用受控 URLProtocol fixtures；沒有執行 TVSourceLiveTests 或 KazumiTVSourceAudit。giriGiriLove/MXdm 真實播放未在本輪重測，不新增端到端 PASS。

## 編譯及實際命令

環境：Xcode 27.2（27B52），tvOS 27.2 Simulator；測試裝置 `594537D4-94B9-4AD8-90E3-38BAD9651D5B`。共用原有套件快取、鎖定既有 resolved 版本；未執行 XcodeGen。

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

Device build 使用同一 build 命令，destination 改為 `generic/platform=tvOS`，derivedDataPath 改為 `tvos/.validation/DerivedData-b3-1-device`。上述只停用該次命令的簽署，沒有改專案 Signing/Team/Entitlements。

| 驗收 | 最終結果 | 證據（相對 tvos/） |
|---|---|---|
| 受控 XCTest | **TEST SUCCEEDED，48/48** | `.validation/b3-11/acceptance-tests.txt` |
| Simulator SDK arm64 | **BUILD SUCCEEDED** | `.validation/b3-11/acceptance-simulator-build.txt` |
| Device SDK arm64 | **BUILD SUCCEEDED** | `.validation/b3-11/acceptance-device-build.txt` |
| 真實 AGE / MPV 播放 | **NOT TESTED** | 本輪禁止真實 AGE POST/遠端資產執行 |
| Apple TV 真機 | **NOT TESTED** | Device SDK build 不是真機驗收 |

XCTest 結果包：`tvos/.validation/DerivedData-b3-4/Logs/Test/Test-KazumiTVSourceTests-2026.12.04_10-55-04-+0800.xcresult`。本地保留初輪/中間檢查日誌，最終結果以上表 acceptance 檔案為準。測試 host 有 Simulator 的 Backlight XPC 訊息；Device build 有既有 AppIntents metadata skipped 警告，均未造成測試或編譯失敗。

## 保護核對與限制

- 開始時保留 48 個既有 untracked 檔案，包括 45 個 AVKit 診斷文件、3 個 B3.8/B3.9 報告。結束時均未改動；本輪另新增本報告。
- 496 個既有檔案（tracked/untracked 加 B3.9 的 42 個本地研究資產）的 SHA-256 核對中，只有本輪兩個允許的 Swift 檔案變更；其餘不變。
- 對照 HEAD 的文字檢查確認 UA flags、UUID 隨機字節/格式、HTTP Headers block、MD5 material 計算式原樣保留。Native codec、protobuf 定義、WASM 資產未改。
- MPV 初始化/Metal/AVKit、正式 Router、iOS/Catalyst、工程設定及 Package.resolved 未改。沒有修改另一個 KazumiTV Clone。
- 原版 `/Users/azhu/Developer/Kazumi` 保持乾淨，HEAD `66caffa212ef152f6420c869bca9aaefc17c3b3c`。
- `git diff --check` 通過，index 為空，沒有 Commit/Push。

尚未解決：真實 AGE Code 6 空字串的原因、hxm 內部狀態/參數綁定、UA flags/UUID/HTTP browser context parity、Code 7/type/player 分流缺口，均不在本輪擴大修復。不能把此輪合成 fixture 的成功當作真實 Response 解密或播放成功。

同步 JavaScript/WASM 仍不能靠現有 deadline/timer 強制中斷；本輪沒有引入硬 CPU/Heap sandbox 或假裝解決這個限制。Go rejection 的處理針對活躍的解析 lifetime，不是 Go 內部實作的正確性證明。後續應在另輪授權下，用新的契約分類收集真實失敗階段，再決定最小協議修復；本輪在此停止。
