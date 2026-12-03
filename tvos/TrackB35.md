# B3.5 — On-device JavaScript Source Runtime

日期：2026-12-04。分支 `feature/tvos-js-source-runtime`，基於 B3.4 `7257498595bfea4a5b99b08679ac62ce0eafe758`。本輪未 Commit／Push，原有 45 個未追蹤診斷檔保留。

## 結果與未完成目標

本輪已有實際程式實作與 Simulator 證據，但 **AGE 取得媒體 URL 的目標尚未完成**。沒有將 iframe、HTML、blob 或成功 RPC 當作可播放來源。

| 驗收項目 | 結果 | 證據範圍 |
|---|---|---|
| 本機 JSContext、Promise、async/await、基本 Browser helpers | PASS | Simulator 受控測試 |
| URLSession fetch／XHR、二進位、Cookie、Headers、Redirect | PASS | 已列明的受控子集；不表示完整瀏覽器語義 |
| 固定 SHA-256 script 載入／拒絕不匹配資產 | PASS | 測試 fixture，及 AGE 真實協議資產 |
| AGE WASM 實例、Go 加密函式 | PASS | 真實資產初始化及固定資料 round-trip |
| AGE POST／protobuf／外層 AES-CBC | PASS | 首線首集實際 HTTP 200、Status=1、Code=6、外層還原 |
| AGE 內層 AES／JSON／媒體 URL | FAIL | hxm_aesdecrypt 返回空字串，JSON 還原失敗 |
| AGE MPV 播放 | NOT TESTED | 沒有媒體 URL，沒有提交 MPV |
| giriGiriLove 2.6／MXdm 2.4 第二線路 | PASS | 最終兩者均由原 MPV 建立 VO 並推進媒體時鐘 |
| sorani 1.0 | PARTIAL | 播放 API HTTP 200/code 200，但 canPlay=false |
| xfdmnext 1.1 | PARTIAL | 官方前端使用的播放 API HTTP 429/rate_limited；不繼續重試限流 |
| Simulator／Device SDK App 編譯 | PASS | arm64，兩者 BUILD SUCCEEDED |
| Apple TV 真機／人工音訊聽證／Remote 操作 | NOT TESTED | 不以 Simulator、自動測試或 AudioUnit 初始化代替 |

**沒有新增端到端 PASS 來源**。17 來源矩陣仍為 2 PASS／10 PARTIAL／5 FAIL；本輪實測上述五個來源，其餘十二個保留 B3.4 結果。aafun XPath 未處理。詳見 [SourceCompatibility.json](SourceCompatibility.json) 的 B3.5 分階段資料，不能把歷史結果說成本輪全部重測。

## App 整合與 on-device 資料流

`TVSourceViews` 只把原有 Resolver 呼叫改為 `TVSourceResolver`，沒有重做頁面或播放 Router：

1. 同一份 `TVStaticMediaResolver` 先處理直鏈、JSON／HTML、固定 iframe；成功立即返回，不建立 JSContext。
2. 共用此次解析的記憶體 `TVCookieJar`，保留靜態頁收到的 Set-Cookie。
3. 靜態解析耗盡後，最多六步重讀／導航，嘗試 AGE、sorani、xfdmnext 的專用 Adapter。
4. 專用 Adapter 沒有適用結果時，嘗試 `TVJavaScriptMediaExtractor` 的受限資料表達式。
5. 必須取得 HTTP(S) 媒體 URL；Provider 返回另一個播放頁時繼續 HTTP／MIME／靜態解析，不能直接算成功。
6. 產生既有 `TVPlaybackRequest`；URL、UA、Referer、匹配 Cookie 交給既有 MPV。保留 Request 的標題／集數及後續呼叫方補上的番劇資料。現有來源未提供已驗證的 Start Position／Live 資料，保持預設值，沒有推測為直播。

所有執行程式、Cookie、協議計算、WASM 與 HTTP 請求都在 App 內。沒有新增 Mac／LAN／NAS Helper、遠端瀏覽器、JavaScript 執行服務或 Cloud Resolver。呼叫來源自身的既有播放 API，不是新增外部解析服務。分析時下載的頁面／腳本只作本機閱讀，沒有成為產品執行依賴。

Original 仍為預設；MPVKit 版本、初始化、Metal／Vulkan／MoltenVK、AVKit Bridge、正式播放器呈現與 iOS／Catalyst 都未修改。`project.yml` 沒有修改；XcodeGen 使用現有遞迴 sources 加入檔案，沒有新 Target、Package 或 Signing 變更。新 import 僅為系統 JavaScriptCore、CryptoKit、CommonCrypto、zlib 等公開能力。

## Runtime 與安全邊界

- `TVJavaScriptRuntime`／`TVJavaScriptContext`：每次執行建立新 JSVirtualMachine／JSContext，在專用 serial queue 執行。JSValue 不傳出佇列，不由網路 Task 強持有；回呼只傳 JSON／Data。
- Promise、async/await 使用 JSC 原生實作；網路回應重新排回同一佇列。未解決 Promise 會由 deadline 結束等待；取消會清除 native Task、回呼與 Context。正常及 active cancellation 已測。
- 每次執行均有獨立 session 儲存；64 KiB 上限，離開 Context 即丟棄，不保存網站帳號資料。
- App-authored Adapter 可以執行協議邏輯；來源輸入必須以 JSON 資料傳入。泛用頁面 JavaScript 不直接 eval。
- `TVJavaScriptMediaExtractor` 把有限語法編譯成 JSON AST，再由 App 自己的 interpreter 計算。支援字串、串接、變數、atob/btoa、percent encoding、JSON.parse/stringify 與有限結果欄位；拒絕任意函式、constructor、迴圈、template code 等。
- AST 有深度／節點／變數展開預算，處理 input 限制與循環；不會因為 URL 看似媒體就執行旁邊的任意程式。只有符合媒體檢查的結果才返回。
- 動態外部 script 最多四次，只能載入 App 明確配置的 URL＋SHA-256 pin；不匹配、未審查的資產都拒絕執行。頁面不能增加 pin。AGE 的固定資產需要維護，不會自動信任網站更新。
- 不提供檔案／程序／系統操作、Node require、Native View 或私有 API。console 不輸出不可信內容，避免 URL／Ticket／Token 洩漏。

**公開 API 的重要限制**：本機 tvOS 27.2 SDK 公開 JavaScriptCore headers 沒有強制 CPU 執行中斷／每 Context heap quota。deadline 只能結束 async 等待，**不能中斷已開始的同步 JS／WASM 無窮迴圈，也不能立即保證釋放那個 Context**；queue 中的 cleanup 要等同步工作返回。SHA-256 pin 與有限網路權限也不是記憶體／CPU sandbox。

因此 `evaluateRemoteScript` 明確拒絕未審查的完整遠端程式，來源泛用後備只接受受限 AST。AGE 是固定雜湊、固定協議資產的專用執行路線，仍沒有硬 CPU／heap 保證；不能宣稱可安全執行任意不可信網站。沒有使用私有 execution-time-limit symbol、dlsym、swizzling 或 WebKit。若後續需求是任意網站腳本的可靠隔離，目前這個架構仍不滿足，須先另案評估。

## Network Bridge／Cookie

`TVJavaScriptNetworkBridge` 使用 URLSession，並非完整瀏覽器網路堆疊：

- 僅 HTTP(S)，拒絕 URL user/password，且 Native 明確配置 exact-origin allowlist。來源腳本不能自行擴大範圍。
- GET／POST／HEAD；Text／JSON／ArrayBuffer、Request／Response Headers。fetch／XHR 的 JSON 與二進位 POST 已實測。
- 預設最多 16 個請求（含 Redirect）、單一回應 2 MiB、合計 8 MiB、單一 Redirect 鏈五跳；script 四次、同時 native 請求八個。請求 body 亦有限制。
- URLSession request／resource timeout 預設 12 秒；Context deadline 預設 20 秒、AGE 30 秒。setTimeout callbacks 有數量與延遲上限。這是受控子集，並非完整 browser timers。
- 手動依目的 URL 選 Cookie；接收 Set-Cookie，處理 Domain／Path／Secure／Expiry／Max-Age。新 Cookie 是 session-only，不寫回既有 PluginCookieStore。
- 同 origin Redirect 保留授權頭；跨 origin Redirect 只保留有限公開頭，清除 Authorization／Cookie／自訂秘密頭，重新選目的 Cookie；禁止跨 origin replay POST／body／body stream。
- JS 跨 origin request 不繼承敏感 Native headers；script 默認 same-origin credentials。Set-Cookie 不暴露給 JavaScript Response Headers。
- fetch AbortSignal、XHR abort／error、Context cancellation 有接線；受控測試驗證預先 abort、政策拒絕、active Context 取消。**XHR transport timeout 回呼、慢速真實網路取消等未做完整惡劣網路驗收**。
- TLS／ATS 使用系統預設，不加入任意信任憑證。沒有實作瀏覽器 CORS／preflight、HTTP cache API、SameSite／partitioned cookie／完整 public-suffix policy；初始歷史 Cookie 的到期資訊仍受上游舊模型限制。

既有 MPV 的 `http-header-fields` 與 Cookie 傳遞方式不變；仍未提供跨 origin HLS 子清單／segment／key／MAP 的獨立憑證政策。不引入 HLS Proxy，不把 Cookie Jar 的測試當成所有 HLS 授權成功。

## Browser Compatibility 清單

| 能力 | 狀態／實際範圍 |
|---|---|
| JS evaluation、Promise、async/await | PASS：App Adapter／受限資料表達式；泛用未審查 remote eval UNSUPPORTED |
| console、atob／btoa | PASS：console 丟棄內容；Base64 與二進位測試通過 |
| URL／URLSearchParams | PARTIAL：HTTP(S) constructor、相對解析、query methods；不具備完整 WHATWG URL setters |
| TextEncoder／TextDecoder | PARTIAL：UTF-8、部分 Latin1 decode；stream／fatal 等未實作 |
| window／location／navigator | PARTIAL：資料 facade；不是 window navigation／完整指紋環境 |
| document／querySelector(All) | PARTIAL：Fuzi snapshot、有界 DOM；簡單 tag/id/class/attribute、descendant selectors |
| createElement／appendChild／removeChild | PASS：受控 DOM 測試；沒有 HTML/CSS layout、innerHTML engine |
| iframe | PARTIAL：節點／src／URL 候選；沒有獨立 browsing context／contentWindow |
| script loading | PARTIAL：固定 URL＋pin 資產；普通 inline／未知外部 script 自動執行 UNSUPPORTED |
| DOMContentLoaded／basic listeners | PARTIAL：相容層產生事件；不是瀏覽器真實 navigation lifecycle |
| fetch／XMLHttpRequest | PARTIAL：上述受控 HTTP 子集；無 streaming body、FormData／Blob／sync XHR 等 |
| localStorage／sessionStorage | PARTIAL：每 Context 記憶體儲存，64 KiB；持久化 UNSUPPORTED |
| WebAssembly | PASS：Simulator 真實 Module／Instance／AGE Go 資產；非泛用不可信 WASM sandbox，真機未驗證 |
| Service Worker／Worker／WebSocket | UNSUPPORTED |
| MSE／EME／blob URL／WebRTC／IndexedDB | UNSUPPORTED；實測相應原生 globals 不存在，相容層沒有假裝補齊 |
| CAPTCHA／Browser Login | UNSUPPORTED；不繞過，不把 Cookie 存在當成驗證完成 |

## AGE 1.6：實際進展與阻塞

使用《学生会也有洞》搜尋到《脑洞学生会》，首線首集。B3.4 的搜尋、集數、播放頁與 iframe 結果保留；本輪重新取得新頁面，沒有使用過期 Ticket 發送請求。

1. AGE 1.6 載入，實際搜尋／章節解析正常（5 條線路）。
2. 播放頁及 `yyds.wuzhoupai.com:8443` 固定 iframe HTTP 200。
3. 只讀研究必要資產：第一份是 jQuery／CryptoJS，第二份包含 Go runtime、打包 WASM、protobuf codec，第三份負責組合請求與播放器 UI。沒有複製整個播放器／第三方原始碼進 repository。
4. 原請求使用 Ticket、Time、Version、Host、UUID、Params 與 Sign；POST 到同 origin 的 `/report-uuid/…`，Content-Type 為 application/x-protobuf。
5. `TVAGEAdapter` 在 Apple TV App 內讀取這些欄位。固定資產 SHA-256：`17e4607113d655a299df52fb8d4e3456dd466ccaf74fc32b98f30d43f97bb7a3`。下載並驗證後才執行；未知版本拒絕。
6. Native 以有界 zlib 解開打包資料；JSC 建立真實 WebAssembly Module／Instance，Go 的 hxm_* exports 成功註冊。沒有啟動 jQuery、廣告、完整網頁播放器或遠端 helper。
7. 由 JSContext 執行必要簽章，透過 URLSession 實際 POST。回應 HTTP 200，protobuf 解碼 Status=1／Code=6。
8. 以 CommonCrypto 實作標準 AES-CBC／PKCS7 外層還原，得到 384 字元的 hex 資料；這些內容與金鑰沒有寫入日誌。
9. 同一 WASM 的 `hxm_aesdecrypt` 對該資料返回空字串；固定 fixture 的 encrypt/decrypt round-trip 為 true。內層 JSON 還原失敗，沒有媒體 URL。

最終原始測試明確是 FAIL：`providerFailure("AGE", "media-json", 6)`。不能由此認定 JSC 不支援 WASM、需要 DOM／WebKit、需要 CAPTCHA，或伺服器協議本身損壞。**內層密文／金鑰／協議分支對齊的根因仍待確認**。大小寫觀察未得到成功結果，未留下猜測性的 normalization workaround。未實作新的私有 API、完整瀏覽器或新 WASM 套件來掩飾失敗。

協議資產按需從來源下載，未把授權未明的第三方程式／WASM 複製進 Bundle／repository；本輪新增的協議 orchestration、AST interpreter 與標準 crypto glue 為獨立撰寫。若未來要內嵌／修改／再分發第三方資產，必須另行確認其授權。

## sorani／xfdmnext

- **sorani**：只讀 Svelte 前端找到 `/api/video/episode/{id}/play?lineCode=…`，不是直接執行 Svelte。Native Adapter 使用頁面當前 episodeId／lineCode，固定 provider API origin，實際 HTTP 200/code 200，但 `canPlay=false`。未獲播放權限，沒有 URL；未假定一定要登入，也未繞過授權。
- **xfdmnext**：只讀 Next 前端找到 `issue-web-playback`；使用頁面的初始 sourceId、當前 episodeId，及已安裝規則已有的 Authorization／apikey，沒有把金鑰複製進程式或報告。實際 HTTP 429/rate_limited；本輪沒有成功回應，沒有證明匿名權限足夠或必須登入。加入 typed rate-limit error，後續 audit 不繼續該來源的其他線路。沒有持續重試或繞過限制。

## 測試／編譯／日誌

沿用既有 App-hosted XCTest Target，沒有新 PoC／UI Automation Framework。31 項受控測試全部通過：原 API／XPath／靜態 16 項、Runtime 7 項、Network／AST 8 項。涵蓋公開 WASM Module／Instance、DOM、Promise、JSON／ArrayBuffer、Context 隔離、active cancellation、deadline、固定 pin／tamper、Headers／Cookie／Redirect、拒絕跨 origin POST replay、標準 AES／MD5 與泛用遠端程式 fail-closed。

最終 live run 有兩項測試：AGE 首線測試 **FAIL**，giriGiriLove／MXdm 真實 MPV 回歸測試 **PASS**；所以整次 xcodebuild test 顯示 **TEST FAILED**，沒有藏起這個失敗。giri 最後 time=1.1473777778／duration=1420.096492；MXdm 第二線 time=0.84／duration=1455.32，均有既有 VO ready／尺寸／首幀等效訊號及 >0.6 秒前進檢查，gpu-next／audiounit。每次沿用原 stop 釋放 Core，再移除 Metal view。

App 的最後 Simulator／generic Device arm64 build 均 **BUILD SUCCEEDED**；不等同真機 Runtime 或人工畫面／音訊驗收。

本機忽略目錄 `.validation/b3-5/` 保留：

- `final-controlled-tests.txt`：31 項受控 PASS。
- `final-age-and-regression.txt`：AGE FAIL 與兩個既有來源 MPV PASS。
- `priority-api-results.txt`：sorani 權限及 xfdmnext 限流回應。
- `final-simulator-build.txt`、`final-device-build.txt`：App 編譯成功。
- `runtime-evidence.txt`：脫敏的關鍵事件；`source-hashes.json`：交付版本 hash。

來源日誌不輸出 Ticket／Cookie／Token／Signature 值。libmpv 或工具輸出的媒體 URL query 亦在本機證據整理時脫敏；完整網頁／協議資產僅存暫存調查位置，不加入版本控制。沒有新人工 Remote 截圖，也沒有重測 Native Scrubber。

實際命令的共同選項：

```sh
xcodegen generate --spec tvos/project.yml --project tvos
xcodebuild test -project tvos/KazumiTV.xcodeproj -scheme KazumiTVSourceTests \
  -destination 'platform=tvOS Simulator,id=594537D4-94B9-4AD8-90E3-38BAD9651D5B' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath tvos/.validation/DerivedData-b3-4 \
  -only-testing:KazumiTVSourceTests/TVJavaScriptRuntimeTests \
  -only-testing:KazumiTVSourceTests/TVJavaScriptNetworkTests \
  -only-testing:KazumiTVSourceTests/TVSourceCompatibilityTests \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

Live test 使用原 opt-in `KazumiTVSourceAudit` Scheme，分別選 `TVSourceLiveTests/testAGEFirstRoute`、`testPriorityProviders`、`testVerifiedPlaybackSources`。沒有更新或安裝規則。最後合併 run 只選 AGE 首線與 verified regression。

```sh
xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath tvos/.validation/DerivedData-b3-4 \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
# Device 命令將 destination 改為 generic/platform=tvOS，DerivedData 改為
# tvos/.validation/DerivedData-b3-1-device。沒有部署真機。
```

## 檔案與下一步

新增 `Application/JavaScript/`：`TVJavaScriptRuntime.swift`（含 TVJavaScriptContext）、`TVJavaScriptNetworkBridge.swift`、`TVCookieJar.swift`、`TVBrowserEnvironment.swift`、`TVBrowserBootstrap.swift`、`TVJavaScriptMediaExtractor.swift`、`TVJavaScriptDataCodec.swift`、`TVAGEAdapter.swift`、`TVSoraniAdapter.swift`、`TVXfdmNextAdapter.swift`。

新增 `Application/TVSourceResolver.swift`、測試 `TVJavaScriptRuntimeTests.swift`／`TVJavaScriptNetworkTests.swift` 及本記錄。修改 `TVMediaPageClient.swift`（可注入同 session Cookie jar）、`TVStaticMediaResolver.swift`（重用字面量的 code/comment 判斷）、`TVSourceViews.swift`（只換 Resolver 呼叫）、既有兩份來源測試（新路線／provider tests／可重用 fixture）、`SourceCompatibility.json`、`README.md`。

下一步優先確認 AGE Code 6 內層密文與固定資產版本的協議對齊，需新的真實成功證據才可標 PASS；sorani／xfdmnext 需在合法可用的權限／限流條件下再驗證，不能以加入完整瀏覽器取代原因分析。未承諾任意遠端腳本安全執行或真機 WASM 已驗證。本輪在此停止，等待指示。
