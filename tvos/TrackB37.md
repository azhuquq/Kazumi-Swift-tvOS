# B3.7 — Common Parser Media Observation Integration

日期：2026-12-04（Asia/Singapore）。本輪完成受控 Common Parser → Native Media Sink → TVSourceResolver 的實際閉環；**沒有取得 AGE 的真實媒體 URL**。沒有 Commit／Push，沒有修改原版 Kazumi、iOS／Catalyst、MPV 初始化／Metal Renderer／AVKit Bridge。

## 研究版本與原版成功路徑的證據邊界

- tvOS 分支：`feature/tvos-js-source-runtime`；HEAD：`7257498595bfea4a5b99b08679ac62ce0eafe758`。B3.5／B3.6 與既有診斷檔仍是未提交工作，沒有回退到任務文字中的較早 checkpoint。
- 原版只讀 Repository：`/Users/azhu/Developer/Kazumi`，`main`，Commit `66caffa212ef152f6420c869bca9aaefc17c3b3c`，Remote `https://github.com/Predidit/Kazumi`。結束時仍乾淨；沒有修改、切換分支或提交。
- 已閱讀 `TrackB35.md`、`TrackB36.md` 及現有 Runtime／Resolver。上游 Common Parser 的來源依據仍是 B3.6 固定 Commit 的 Apple WebView 實作與 Common Hook，沒有複製整套播放器。
- 使用者新安裝的原版為 `/Applications/Kazumi 2.app`，Bundle `com.example.kazumi`，版本 `2.4.7`／Build `20407`。這與另一個 Swift fork App 不同；二進位對應的 Git SHA **UNKNOWN**。
- 本輪開啟原版並嘗試搜尋同一番劇，但 Flutter 搜尋欄無法透過目前操作工具可靠保留輸入，得到的是預設熱門搜尋內容，沒有進入指定 AGE 第一線第一集。沒有因此修改原版或注入程式。

因此以下全部是 **UNKNOWN**：原版當前能否成功播放同集、實際命中 Response.text／XHR／DOM 哪個 Hook、實際 iframe 路徑、成功 HLS 的 MIME／Response URL、頁面成功所需 Script 順序。不能以「原版原始碼具備 Hook」推定 AGE 已經命中它。依本輪要求，繼續完成可獨立驗證的 Media Sink，而沒有擅自放行 AGE 任意網頁腳本。

## 本輪檔案

新增（路徑以 `tvos/` 為基準）：

- `KazumiTVMPVProbe/Application/JavaScript/TVMediaObservation.swift`：Candidate、Native Sink、Session／Generation／Frame 與 Native response proof。
- `KazumiTVMPVProbe/Application/JavaScript/TVCommonParserHooks.swift`：Response.text、XHR、DOM 三種觀測入口，均直接呼叫 Native。
- `KazumiTVMPVProbe/Application/JavaScript/TVPageScriptLoader.swift`：先審核再執行的有序 classic inline／external script plan。
- `KazumiTVSourceTests/TVCommonParserTests.swift`：7 項受控整合測試，沿用現有 URLProtocol fixture／XCTest Target。
- `TrackB37.md`：本報告。

修改既有 B3.5 未提交檔案：

- `Application/JavaScript/TVJavaScriptRuntime.swift`：安裝 Hook 與 Native callback、註冊 Native response proof、受控頁面執行／取消／清理。
- `Application/JavaScript/TVBrowserBootstrap.swift`：Response／XHR proof 關聯、DOM 明確更新通知、可控 DOMContentLoaded，以及拒絕的 blob URL 不再使舊候選收集器拋出未捕捉例外。
- `Application/JavaScript/TVBrowserEnvironment.swift`：頁面模式延後 DOMContentLoaded，原 adapter 模式保留原行為。
- `Application/TVSourceResolver.swift`：共用 Cookie jar 與可注入網路設定；每次解析建立 Session；消費第一個有效 Candidate 並建立現有 TVPlaybackRequest。

以上 `Application/` 均指 `KazumiTVMPVProbe/Application/`。未修改 `TVAGEAdapter.swift`，保留 Native 協議／hxm_aesdecrypt。未修改 README、SourceCompatibility.json 或 B3.5／B3.6 報告；不把受控 fixture 通過誤寫成新增真實來源支援。B3.5 交付 hash 對照只有上述四個既有檔案改變；此前 45 個未追蹤診斷檔逐一 SHA-256 核對均未變。

## Media Observation 流程

```text
TVSourceResolver.begin(session UUID, generation)
  → 既有 Direct／Static 路線優先
  → 僅匹配 Native reviewed page policy 時啟動 Common Parser
  → 建立隔離 JSContext／Frame 與相同 Session Cookie jar
  → bootstrap → 安裝三種 Hook → reviewed page scripts → DOMContentLoaded
  → Native __tv_observe callback
  → Native Sink 驗證 Candidate／Native response proof／Session
  → consumeFirst（只消費一次）
  → TVPlaybackRequest（URL／UA／Referer／scoped Cookie）→ 原有 MPV 路線
```

### Response.text

包裝 `Response.prototype.text`，對原 Promise 加入觀測，向網站呼叫端回傳**同一個原 Promise**；保留 bodyUsed、文字結果與拒絕行為。只有 HLS body prefix 才提交 `Response.url`。Response.json 不藉由包裝 text 產生假 HLS；XHR 內部讀取 body 亦不重複計為 response 來源。

### XMLHttpRequest

包裝 `open`，對該 XHR 註冊 load listener；重用 XHR 時移除舊 listener。只在 responseType 為空字串或 text 時讀取 responseText，確認 HLS 後提交 responseURL。ArrayBuffer 不嘗試讀文字。最終 URL、Status、MIME 與 body 由 Native URLSession response proof 再次確認。

### DOM

初始掃描已連接文件中的 video 及 video 下的 source；本 Runtime 自己的 `.src`／`setAttribute('src', …)`／`appendChild` 提供明確更新通知。離線節點不提交，之後連接文件可重新掃描。測試確認 `typeof MutationObserver === 'undefined'`；**沒有實作或冒稱完整 MutationObserver**。

初次測試發現 blob src 使舊 JS 候選陣列的 URL 轉換拋出例外；修正為安全跳過不能由本 Runtime URL helper 解析的候選，保留 DOM 原值，Native 仍拒絕 blob/data。重新執行全部受控測試通過。這不是 blob 播放支援。

### Candidate 與 Native 防線

Candidate 包含 URL、Source（response／xhr／dom）、Frame Origin、Page Origin、Session UUID、Generation、MIME、HTTP Status、Format、Detection Evidence。DOM 沒有已完成的 HTTP response，所以 MIME／Status 為 nil，證據只標明可信直接媒體副檔名，沒有宣稱已下載／解碼。

- 只收 HTTP／HTTPS，拒絕帶 user/password 的 URL、blob/data 及普通非媒體 URL。
- Response／XHR 必須帶 Native 產生、綁定 Session 與 Frame 的 proof；URL 必須與真實 response URL 相同、Status 必須 2xx、Native body prefix 必須是 HLS。JSON／protobuf／HTML MIME 不接受。
- DOM 接受現有 direct-media 副檔名驗證；不是任意網頁 URL 或把 iframe 當媒體。
- URL 去重，第一個有效結果鎖定；取消／過期 Generation／其他 Frame proof 均不能污染新解析。Resolver 最後回傳前再次確認 Session 與 Task cancellation。
- 有已知廣告 host／path 過濾，但不是完整廣告分類器，未知廣告仍是限制。副檔名候選也不等同 MPV 播放成功。
- 不記錄完整 Candidate URL、Cookie、Ticket、Sign 或 Headers；只記錄 Session／Generation／類型／驗證證據。

## Script Loader 與瀏覽器相容性

只有 Native 預先配置的精確 page origin、inline SHA-256 及 external URL→SHA-256 才能執行。先審查整頁 script plan，才開始執行；保持 classic scripts 的文件順序，等待 external 完成，最後發出 DOMContentLoaded。Hook 在任何頁面 script 前安裝。

沿用網路 origin allowlist、redirect 敏感 Headers 過濾、Cookie Domain／Path／Secure／Expiry、請求／response／總位元組限制、取消與 deadline。頁面最多 8 個 script；現有 Runtime 每 Context 最多 4 次 external script 載入。未審查或 hash 不符 fail-closed。

**正式預設的 reviewed page registry 仍為空**；本輪只配置受控 fixture 的 manifest。AGE 尚無已證實且經審查的成功 script 清單，因此沒有自動執行其任意遠端 JavaScript，也沒有聲稱 Common Parser 已啟用 AGE。

| 能力 | 本輪狀態／限制 |
|---|---|
| Response.text／XHR HLS → Native | 受控 Simulator 測試 PASS |
| 初始 DOM／明確 src 更新 | 受控 Simulator 測試 PASS；只支援有限節點／selector API |
| 有序 classic inline／external | 精確 pin 的 fixture PASS；不是任意網站相容 |
| MutationObserver | UNSUPPORTED，沒有假 API |
| iframe | 既有靜態 iframe URL 導航保留；沒有子 frame JS browsing context／all-frame 執行 |
| module／async／defer／nomodule script | Loader 明確拒絕，沒有冒稱瀏覽器排程語義 |
| document.write／完整 DOM／CSS／layout | UNSUPPORTED |
| WASM | 保留 B3.5 的 JSC helper；本輪不是 AGE WASM 成功證據 |
| Service Worker／MSE／EME／blob 播放 | UNSUPPORTED |
| WebSocket／WebRTC／IndexedDB | UNSUPPORTED |
| Cookie／Fetch／XHR | 有限 URLSession facade；不是完整 CORS、瀏覽器 cache／SameSite／登入環境 |
| CPU／Heap 強制隔離 | 公開 JSContext 沒有本輪可用的可靠硬限制；deadline／timer 不能中止卡住的同步 JS，也不能充當記憶體配額 |

## 實際驗證

環境：Xcode 27.2，tvOS 27.2 SDK；Apple TV Simulator arm64，UDID `594537D4-94B9-4AD8-90E3-38BAD9651D5B`。沒有 Apple TV 真機驗收。

| 驗證 | 結果與證據 |
|---|---|
| HLS Response.text | PASS：原文字／bodyUsed 保留，Candidate 使用 redirect 後的 response URL |
| 普通文字／第二次讀取失敗 | PASS：不誤報，Promise rejection 保留 |
| XHR HLS | PASS：Native Source=xhr、使用 responseURL |
| Binary XHR | PASS：ArrayBuffer byteLength 正確，沒有 Candidate |
| DOM 初始／source 更新／video.src 更新 | PASS：三個獨立 Session；blob 不提交，後續 HTTP URL 可提交 |
| Stale／取消／偽造 proof／重複 URL | PASS：舊 Generation、錯 URL、JSON／protobuf、blob/data、已知廣告被拒絕 |
| Script 順序／pin | PASS：inline→external→DOMContentLoaded；未審查 inline 被拒絕 |
| Resolver 真正消費 Candidate | PASS：`B37_RESOLVER consumed=1 source=response format=hls headers-preserved=true`；同時斷言最終 request URL／UA／Referer／Cookie，沒有只留在 JS array |
| 全部受控回歸 | **38 tests，0 failures，TEST SUCCEEDED**（本輪 7 + 原 Runtime 7 + Network 8 + Static／XPath 16） |
| giriGiriLove 2.6 | PASS：同番劇，cht 第一集；MPV ready／首幀等效訊號，time=1.1473777778、duration=1420.096492，gpu-next／audiounit |
| MXdm 2.4 第二線 | PASS：第一線 MPV 未開啟；第二線 MPV time=0.84、duration=1455.32，gpu-next／audiounit；不將第一線標 PASS |
| Simulator App build | **BUILD SUCCEEDED**，generic tvOS Simulator arm64 |
| Device SDK App build | **BUILD SUCCEEDED**，generic tvOS arm64；不等同部署／真機播放 |

兩個 live regression 由現有 opt-in SourceAudit scheme 實際搜尋、選集、解析及 MPV 解碼／時鐘前進；沒有只用回傳 URL 判定通過。沿用既有 cleanup，結束後 stop Core 並移除 Metal view。音訊只有 audiounit 路徑訊號，**沒有人工聽證，聲音是否正常未驗收**。

### AGE 結果

**沒有取得 AGE 真實媒體 URL，沒有 AGE 播放 PASS。** 本輪沒有取得原版成功 trace，不知道應啟用哪組頁面 script；Common Parser production registry 因而仍空。既有 Native Adapter、hxm_aesdecrypt 與 B3.5 Code 6 阻塞紀錄保留，未因本輪靜態審計直接刪除，也未重試 Code 6／401／429／CAPTCHA。B3.5 失敗是歷史證據，並非本輪重新實測結果。

### 命令與本機證據

```sh
xcodegen generate --spec tvos/project.yml --project tvos
xcodebuild test -project tvos/KazumiTV.xcodeproj -scheme KazumiTVSourceTests \
  -destination 'platform=tvOS Simulator,id=594537D4-94B9-4AD8-90E3-38BAD9651D5B' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath tvos/.validation/DerivedData-b3-4 \
  -only-testing:KazumiTVSourceTests/TVCommonParserTests \
  -only-testing:KazumiTVSourceTests/TVJavaScriptRuntimeTests \
  -only-testing:KazumiTVSourceTests/TVJavaScriptNetworkTests \
  -only-testing:KazumiTVSourceTests/TVSourceCompatibilityTests \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

Live：相同 test 選項，scheme 換 `KazumiTVSourceAudit`，只選 `KazumiTVSourceTests/TVSourceLiveTests/testVerifiedPlaybackSources`。沒有安裝／更新規則。

```sh
xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -destination 'generic/platform=tvOS Simulator' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath tvos/.validation/DerivedData-b3-4 \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

Device 命令同上，destination 為 `generic/platform=tvOS`，DerivedData 為 `tvos/.validation/DerivedData-b3-1-device`。未部署真機、未更新依賴／Package.resolved、未修改 project.yml。

忽略目錄 `tvos/.validation/b3-7/`：`generate.txt`、`controlled-tests.txt`、`live-regression.txt`、`simulator-build.txt`、`device-build.txt`、`runtime-evidence.txt` 與 `source-hashes.json`。保留初始 DOM 失敗日誌 `common-first.txt`／`final-controlled-tests.txt`，最終以 `controlled-tests.txt` 為準。工具／libmpv 輸出的 URL query 已在本機整理時脫敏；不把私人頁面或協議資產加入版本控制。沒有新的人工 Remote／Scrubber 驗收。

## 下一步與停止邊界

1. 人工在原版同一 AGE 第一線第一集取得真正成功 trace，只記錄 Hook 類型、脫敏 origin／MIME 與必要 script 版本；若原版本身失敗，也應先保留該結果。
2. 以成功證據審查最小 script／WASM／API 清單，再建立原生 pinned policy。缺失的 Browser API 必須逐項證實，不能以這次 fixture PASS 宣稱完整 AGE 相容。
3. 只有 Common 路線真正取得可由 MPV 使用的媒體 URL 後，才重新評估 Native AGE Adapter 的定位。同步 JS 硬中止與完整 iframe context 仍是架構限制，不能靠放寬安全條件掩蓋。

本輪在此停止；沒有繼續修改播放器或進入其他階段。
