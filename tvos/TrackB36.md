# B3.6 — Upstream Kazumi Resolver Parity Audit

研究日期：2026-12-04（Asia/Singapore）。本輪只讀研究；唯一新增檔案為本報告。沒有修改 App、原版 Kazumi、規則、依賴或工程，沒有建立 PoC、編譯／啟動播放器、Commit／Push。

## 1. 實際研究版本與證據邊界

| 工作區／來源 | 實際分支、Commit 與狀態 |
|---|---|
| `Kazumi-Swift-tvOS` | `feature/tvos-js-source-runtime`；HEAD `7257498595bfea4a5b99b08679ac62ce0eafe758`；保留 7 個 tracked 修改、14 個 B3.5 新檔，以及既有 45 個未追蹤診斷檔。B3.5 尚未提交 |
| 本機 `/Users/azhu/Developer/Kazumi` | `main`；HEAD `66caffa212ef152f6420c869bca9aaefc17c3b3c`；工作區乾淨；Remote `https://github.com/Predidit/Kazumi` |
| 原版 App 宣告版本 | `pubspec.yaml:4`：`2.4.7+20407`；`lib/request/config/api_endpoints.dart:8`：App 規則 API Level **9** |
| Kazumi 遠端只讀核對 | 本次 `git ls-remote origin HEAD refs/heads/main` 與本機 HEAD 一致；這是查詢當時的結果，不代表將來仍為最新 |
| KazumiRules | 本機 Developer 目錄沒有該 Clone；只讀查詢遠端 `main`／HEAD 為 `f2cc4121d10f5cf247d2e92cf933a085caa59950`，依此固定 SHA 讀取 AGE.json 與 README，沒有 clone／checkout／fetch 到任一研究工作區 |

任務所列 `a5798e5b526d18918e90920df1cc5c94f7872915` 是目前 HEAD 的祖先（B3.3），不是本輪實際 HEAD。沒有為了符合文字描述而切換分支／回退工作；本報告比較的是上述 **本機原版 Commit + tvOS B3.5 未提交內容**。

執行了兩邊的 `git status --short --branch`、`git rev-parse HEAD`、`git remote -v`，並用 `rg`／帶行號讀檔追蹤。未發現這兩個 Repository 的 AGENTS.md；原版 README 僅用於版本／平台背景，解析結論以程式碼為依據。研究開始時對 tvOS 66 個既有 dirty／untracked 檔案建立記憶體 hash 清單，交付時核對未變。

證據分類：

- **原始碼確認**：可以由固定 Commit 或本地檔案直接驗證。
- **既有實測**：B3.5 的現有日誌／矩陣；本輪沒有重新執行測試。
- **推論／建議**：由上述證據推導，不代表 AGE 已播放成功，也不代表原版當前能播放同一集。

## 2. 核心結論

1. 原版 AGE 1.6 使用 **Common Parser**，不是 Legacy Parser。上游 AGE.json 沒有 useLegacyParser；`Plugin.fromJson` 將缺省值設為 false。[R1]、[U8] L80–100。
2. 原版線上影片走 **真實 Headless WebView 執行來源網站，再觀測媒體輸出**。它沒有在 Kazumi 的 Dart Resolver 中重建 AGE 的 Ticket／Sign／protobuf／AES 協議。[U1] L589–648、[U2] L63–105、[U5] L204–312。
3. Common Parser 的核心不是「找出 hxm_aesdecrypt 的回傳值」，而是抓取後續的 HLS text 或 video/source URL。網站若需要協議解密，原版把這項工作留給網站腳本及 WebView 執行環境。
4. B3.5 更接近 **原生協議編排 + JSC/WASM helper**，尚未具備原版的頁面執行／攔截閉環。實作 fetch、XHR、Response.text 不等於已實作媒體攔截。
5. **不能由原始碼判定原版 AGE 當前究竟命中 Fetch、XHR 還是 DOM 路徑**。本輪沒有在原版執行同集成功 trace；「原版具有這些攔截能力」和「AGE 此刻經某個 Hook 成功」必須分開。

## 3. 原版 Resolver 的端到端流程

### 3.1 搜尋／章節與播放解析是兩個階段

`Plugin.traceSearch`／`traceChapters` 呼叫共用 RuleEngine；RuleEngine 根據 searchMode／chapterMode 選 API 或 XPath。AGE 沒有指定這兩個 mode，所以 `RuleMode.normalize` 選 XPath。搜尋結果提供詳情頁；章節 XPath 從各線路 `<a href>` 讀取播放頁 URL，正規化後放入 `Road.data`，顯示名稱放入 `Road.identifier`。這裡並沒有解出媒體。[U8] L185–229、[U9] L36–95、L130–164、[U10] L153–205、[U11] L1–7。

### 3.2 集數頁 URL 進入 Resolver

1. `VideoPageController._resolveOnlineEpisode` 從選定 Road／index 取 `Road.data[index]`，建立 `EpisodeRef.pageUrl`。[U1] L315–333。
2. `changeEpisode` 開新 playback session，取消舊解析，停止舊播放器；檢查 stale session 後，用 `normalizeEpisodeUrl(currentPlugin.baseUrl, pageUrl)` 得到 URL。[U1] L418–473。
3. `_resolveWithVideoSourceService` 呼叫 `WebViewVideoSourceService.resolve(url, useLegacyParser: currentPlugin.useLegacyParser, offset: offset)`。這個介面沒有接收 AGE 專用 cipher／Ticket／Plugin header 組合。[U1] L589–610。

### 3.3 Headless WebView 的建立與任務生命週期

`WebViewVideoSourceService` 每個實例持有一個 VideoWebviewController；`_resolveTail` 串行執行，新的 request 取消舊 request。首次解析才透過 Factory 取得 Controller 並 `init()`；之後呼叫 `loadUrl`，等待 `onVideoURLParser.first` 與 cancel 競賽。線上呼叫未傳 timeout，使用此實作預設 15 秒，不能把介面或下載 lease 的 30 秒誤認為所有呼叫的實際值。[U2] L15–50、L63–96；[U3] L88–93。

Factory 的選擇：Windows／Linux 各自獨立；macOS、iOS 使用 AppleImpl；Android 支援 document-start script 時使用 AndroidImpl；其餘回退 GenericImpl。Factory 沒有 tvOS 分支。[U4] L96–112。

Apple／Generic 都建立 `PlatformHeadlessInAppWebView` 並 `run()`，不是單純的 Dart JS evaluator。Apple 使用 `flutter_inappwebview_macos`／iOS plugin；本機 lock 是兩者 1.1.2、platform interface 1.3.0+1，macOS registrant 的 L15／L36 也確認註冊該 plugin。此 Repo 沒有把 WebView 引擎本身用 Dart 重做。[U5] L15–123、[U6] L21–75。

### 3.4 JavaScript、UserScript 與 Native Bridge

- Apple：`addJavaScriptHandlers` 註冊 LogBridge 及依模式選擇的 VideoBridgeDebug／JSBridgeDebug；`addUserScripts` 在真正 loadUrl **之前**配置注入時間與 all-frame 設定。[U5] L126–141、L144–201、L204–317。
- Generic：透過 `_onLoadStart`／`_onLoadStop` 的 `evaluateJavascript` 注入。document-start 精準度不能等同 Apple 的原生 UserScript，這也對應 Factory 為何將支援 document-start 的 Android 另行分流。[U6] L53–63、L156–270；`webview_feature_service.dart:10–18`。
- 網站自己的 inline／external JS、Promise、動態載入與子 frame 由 WebView 執行；Kazumi 另外加的是觀測腳本。不是只執行 Kazumi 注入的那幾段。
- JS 用 `window.flutter_inappwebview.callHandler(...)` 將結果傳回 Dart。Common handler 接收包含 http 的 URL、設置完成旗標、unload，再 `notifyVideoSourceResolved`。[U5] L185–199、[U6] L137–151。

### 3.5 產生 VideoSource，然後初始化播放器

`notifyVideoSourceResolved` 發出 `{url, offset, format}` event；service 包成 `VideoSource(type: online)`。`VideoSource` 沒有 Cookie／實際網路 Headers 欄位。Apple／Generic 這些 notify 呼叫沒有另外指定 format，所以使用 auto，不能因 Hook 看到了 HLS 就假定所有平台都帶 m3u8 format hint。[U4] L13–17、L59–68；[U2] L100–105；[U3] L15–33。

呼叫端檢查 session 後建立 `PlaybackInitParams(videoUrl: source.url, offset, format, …)`，依規則另建 UA／Referer，然後 `playerController.init(params)`。本輪只借鑑解析流程，不移植原播放器。[U1] L612–650。

成功／失敗／取消後 service 的 finally 會 unload；Apple 載入 about:blank，Generic 也取消 poll timer；service.dispose 才真正 dispose Headless WebView。下載用 resolver pool 可以有多個 worker，並非讓同一 WebView 同時處理多個頁面。[U2] L112–140、[U5] L320–331、[U6] L426–441、`video_source_resolver_pool.dart:6–31,138–168`。

## 4. Common／Legacy／Apple／Generic 的具體差別

### 4.1 Common 的 Fetch／Response 路徑

Apple 的 `blobParserScript` 在 **AT_DOCUMENT_START、forMainFrameOnly=false** 注入。它保存原 `window.Response.prototype.text`，覆寫 text()，呼叫原方法並保留 Promise 結果；若內容 trim 後以 `#EXTM3U` 開頭，將 **Response.url** 交給 VideoBridgeDebug。[U5] L228–241、L303–307。

精確限制：

- 這不是覆寫 window.fetch，也不是接管所有 Fetch 回應；**必須有程式呼叫該 Response 的 text()**。
- 只有呼叫 arrayBuffer()／json()／stream reader 的回應，不因有這段 text hook 就保證被捕捉。
- `blobParserScript` 這個名字不代表能解出 blob 內容、模擬 MSE 或解 DRM。它主要觀察 blob/MSE 播放背後可能出現的 HLS text。

Generic 在 onLoadStart 加同類 wrapper，另外嘗試進入 iframe.contentWindow，包裝子 frame 的 Response.text。[U6] L156–203。

### 4.2 Common 的 XMLHttpRequest 路徑

Apple 保存原 XHR.prototype.open，包裝 open 並註冊 load listener；讀 responseText，前綴是 `#EXTM3U` 時傳回 open 的第二個參數（請求 URL）。原 open 仍正常執行。[U5] L243–255。

**這不是解碼任意 XHR body**。例如 responseType=arraybuffer 時讀 responseText 可能拋錯，程式以 catch 忽略；沒有 protobuf decoder 或 Ticket 回應解密。AGE 的二進位協議請求與後續的 HLS text 是不同階段。Generic 在主 frame 和可存取的 iframe 也配置同類 Hook。[U6] L174–218。

### 4.3 Common 的 video／source DOM 路徑

Apple 在 document-end、所有 frame 注入，先掃描 video，再監察 document.body 的 childList／subtree／src attributes。video.src 可用時回傳；否則讀 video 下的 source.src。明確略過空值、blob URL 和部分廣告字樣。[U5] L258–312。

MutationObserver 不等於「所有 DOM 改動都一定支援」：此版本的 attribute branch 只直接處理 VIDEO，沒有對 SOURCE attribute 的所有變化另作完整處理。Generic 的同類 observer 加上初始掃描，並以每秒 Dart timer 補掃 video/source。[U6] L267–328、L368–423。

### 4.4 iframe 與跨 origin

- **Apple Common**：UserScripts 的 forMainFrameOnly=false 表示設計上在各 frame 的自有 JS context 注入，不依靠主 frame 直接跨域讀別的 window。這仍是 plugin／WebView 的能力，不是 JSC 自帶的 frame 模型。
- **Generic Common**：手動讀 contentWindow／contentDocument、綁 load、監察新增 iframe。跨 origin 存取可能受同源政策阻擋，程式有 try/catch，不能說它可以無條件讀取任意跨域 iframe。[U6] L188–262。
- **Legacy**：將 iframe src 傳回 Dart，嘗試從 URL query 的值中找出含 m3u8／mp4 的內嵌 HTTP URL，經 `decodeVideoSource` 編解碼後才 notify。不是 fetch／XHR Hook，也不是通用遞迴解密或讀取每個 frame 的所有 JS。[U7] L6–24；[U5] L156–181、L207–225。
- Apple Legacy 是 document-end 的初次 iframe 掃描；這個檔案沒有 Generic Legacy 那套 MutationObserver＋一秒 poll。[U6] L331–423。兩個平台實作不能混寫成一個保證。

### 4.5 Generic 額外的原生 request callback

Generic 的 shouldInterceptRequest 在非 Legacy、尚未完成時，判斷 `.m3u8` path 或 Range `bytes=` 請求（排除部分非影片副檔名及廣告），直接通知來源。這是配置在 Generic 的原生 request callback，不存在於本次 AppleImpl 的同一條實作路徑；平台 plugin 實際可攔哪些資源，本輪未 runtime 驗證。[U6] L37–51、L444–474。

### 4.6 不應照搬的上游細節

- Apple `hasInjectedScripts`、Generic `hasRegisteredHandlers` 只在第一次 load 時初始化 handlers／scripts。若同一 controller 被拿去改 parser mode，可能仍保留首次設定；這是程式碼風險推論，本輪未重現，不建議原樣複製。[U5] L129–134、[U6] L81–88。
- 上游 Common callback 驗證相對寬鬆，不能因它只檢查含 http 就放寬 tvOS 的媒體驗證。
- 原版日誌會寫出 URL／console。tvOS 的敏感資訊脫敏、Network allowlist、Cookie scope 與取消控制應保留，不照搬原始日誌內容。

## 5. AGE 1.6 規則與本地安裝對照

本輪直接讀取目前 Simulator App 的 UserDefaults 規則 JSON，未安裝／更新／移除規則，也未啟動 App。與固定 Rules Commit 的 AGE.json 比較，**上游全部已提供欄位都相同**。主要欄位如下。[R1]

| 欄位 | 上游 AGE.json | 本地安裝／實際語義 |
|---|---|---|
| api／version | 5／1.6 | 相同；不要把 rule API level 當成 JS runtime 版本 |
| useLegacyParser | 未提供 | 本地明確 false；上游預設 false → Common |
| searchMode／chapterMode | 未提供 | 本地 xpath；上游缺省同樣為 XPath |
| useWebview／useNativePlayer | true／true | 相同；是保留的 schema 欄位，不是 AGE 專用解碼器宣告 |
| adBlocker | true | 相同；不等同 Resolver 已取得媒體 |
| userAgent／referer | 空字串／未提供 | 本地空字串；無規則要求的額外 Referer |
| baseURL | `https://www.agedm.io/` | 相同 |
| searchURL | `/search?query=@keyword`（同一 base） | 相同 |

XPath 亦逐字相同：searchList=`//div[2]/div/section/div/div/div/div`；searchName、searchResult 均為 `//div/div[2]/h5/a`；chapterRoads=`//div[2]/div/section/div/div[2]/div[2]/div[2]/div`；chapterResult=`//ul/li/a`。

本地額外欄位是 useLegacyParser、usePost、searchMode、chapterMode、referer、antiCrawlerConfig 等序列化預設值，不是主要規則內容不一致。規則沒有指定固定播放頁模板、cipher、protobuf schema 或 iframe host；播放入口來自當時章節 HTML 的 href。本地 B3.5 樣本是 `/play/20260293/1/1`，不能據此把所有 AGE 線路都綁定為同一個 yyds 供應商。

Rules README 說明 Legacy 是 iframe src 方式，與 Common JS Hook 區分；API Level 5 的說明包含 HLS ad filtering，並非新增 AGE 專用 Native Resolver。[R2] 原版 `lib`／`test` 搜尋 AGE 域名、hxm_*、RequestData／ResponseData、report-uuid 等，沒有找到該供應商協議的專用實作；實際 VideoSource 呼叫鏈是共用 WebView。這個結論限於研究 Commit，不外推其他 fork／網站資產。

## 6. B3.5 的實際架構與差距

本地對照檔案為未提交的 B3.5 版本：

- [TVSourceResolver.swift](KazumiTVMPVProbe/Application/TVSourceResolver.swift)：L8–12 靜態優先；L28–51 頁面迴圈、provider、有限 JS-data；L56–61 產生原 MPV Request。
- [TVAGEAdapter.swift](KazumiTVMPVProbe/Application/JavaScript/TVAGEAdapter.swift)：L9–43 固定 host、資產 pin、config 與 Runtime；L59–97 自行編排協議。
- [TVJavaScriptRuntime.swift](KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptRuntime.swift)：L6–19 拒絕完整未審查 remote eval；L36–88 queue／Promise／deadline／cleanup；L143–195 Network callback／pinned script。
- [TVJavaScriptNetworkBridge.swift](KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptNetworkBridge.swift)：L29–44 allowlist；L65–97 request／bytes／headers；L119–139 Redirect。
- [TVBrowserEnvironment.swift](KazumiTVMPVProbe/Application/JavaScript/TVBrowserEnvironment.swift)：L13–30 Fuzi 靜態 snapshot。
- [TVBrowserBootstrap.swift](KazumiTVMPVProbe/Application/JavaScript/TVBrowserBootstrap.swift)：L78–117 自製 Response／fetch／XHR；L122–155 有界 DOM／candidate list／合成事件。
- [TVJavaScriptMediaExtractor.swift](KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptMediaExtractor.swift)：L7–36 僅從 script 字串編成有限 AST，計算其資料後返回候選 URL。

| Capability | Upstream Kazumi | B3.5 tvOS | Gap |
|---|---|---|---|
| JavaScript execution | 網頁及其依賴由真實 WebView 執行；另注入觀測腳本 | App Adapter＋固定 pin 的資產；一般頁面 JS 不自動執行 | 尚無同等來源頁面執行流程；不能靠移植 Hook 字串補齊 |
| Promise / async | 瀏覽器 Promise、事件與頁面生命週期 | JSC Promise、serial queue、native callbacks、合成 timers | 基本功能已有；並非完整 navigation／load／event-loop parity |
| Fetch interception | Common 包裝 Response.text，匹配 HLS 前綴 | 自製 fetch 可用 URLSession 取得 body，但沒有自動 HLS sink | **提供 fetch 不是攔截已完成**；缺 URL/body/format 觀測回傳鏈 |
| XHR interception | 包裝原生 open＋load，讀 responseText | 自製 XHR 可送出請求及事件；無自動媒體偵測 | 缺 observer sink；arraybuffer 與文字用途也須分開 |
| Response.text | 原瀏覽器 text() 再包 wrapper，檢測 #EXTM3U | 自製 Response.text 只消耗 bytes／decode；不是 reader hook | 沒有 manifest prefix 檢測；沒有保持原頁流程的完整瀏覽器語義 |
| DOM | 真實 DOM、script parser、原生 API | Fuzi snapshot＋有限 JS Node，沒有完整 HTML／CSS engine | nodeName、getElementsByTagName、currentScript／parentElement 等上游／網站可能需要的 API 未形成對等環境 |
| MutationObserver | Common/Generic Legacy 依實作監察 mutation | 沒有 MutationObserver 實作 | 現有 appendChild／src recording 不等於 mutation records、observer delivery 或相容節點介面 |
| iframe context | Apple all-frame UserScripts；Generic 手動嘗試子 frame | iframe 只是一個 Node；來源導航另以 HTTP 完成 | 無獨立 window/document、contentWindow/contentDocument、frame script lifecycle 或同源邊界模型 |
| WASM | 是否執行／支援由網站及 WebView 引擎決定；Resolver 沒有 AGE WASM 程式 | AGE pinned Go/WASM 在 Simulator 建立成功 | 這不是缺少 WASM 引起的已證實失敗；真機及完整頁面依賴仍未知 |
| HLS detection | #EXTM3U text、video/source；Generic 另有 request callback | 靜態副檔名／MIME／有限字面量、Provider 解碼 URL | 缺 upstream-style 自動觀測；不能把 protobuf HTTP 200 當作 HLS |
| Cookie / Headers | WebView 平台網路；最終 VideoSource 只含 URL/offset/format，播放端另建 UA/Referer | resolution-scoped native Cookie jar、Headers、Redirect policy、MPV Request | B3.5 有明確 scope 控制；仍不等同瀏覽器 Cookie／CORS，也不能假定上游會完整匯出所有媒體 Headers |

另有三個直接影響下一步的差距：

1. `__tv_mediaCandidates`／`__tv_extractMedia` 目前只是 JS array／記錄函式。正式 Swift extractor 返回的是自己 AST 算出的字串；沒有讀取這個 array 或以 Native callback 消費它。即使補上 DOM Recording，也還沒完成「來源頁 → 偵測 → Native Resolver」鏈。[Bootstrap L122–153；Extractor L28–35]
2. `TVSourceResolver:36` 的 AGE Adapter 若拋錯，整個 resolve 直接離開；不會再到 L44 的 JS-data extractor。只有不適用而返回 nil 才會繼續。這不是「Native 協議失敗後已有完整 browser fallback」。429／登入等停止條件仍應保留，不能盲目重試。
3. 同名 API 不足以相容：B3.5 `document.referrer` 固定空字串，DOMContentLoaded 是 bootstrap 合成事件；iframe 不會真正載入自己的 context。這些是具體差距，但**沒有證據說其中哪一項造成 Code 6 的空字串**。

### 6.1 Headers／Cookie 不應簡單認為上游比較完整

原版 Apple／Generic WebView init 都使用 getRandomUA；服務 resolve 的參數沒有傳入 Plugin UA／Referer。最後播放又依 Plugin 建 UA／Referer，因此兩段 UA 不一定相同。[U5] L36–41、[U6] L26–31、[U1] L633–642。

`PluginCookieManager` 是搜尋／規則請求的獨立 session jar，可從驗證頁收 document.cookie 與 UA；不能把它與解析 WebView 的平台 cookie store、MPV cookie 自動視為同一份。這條 VideoSource 回傳路徑沒有看到完整 Cookie／媒體 request headers 匯出。B3.5 的同 session UA／Cookie scope 與跨 origin Header 保護應保留，不照搬上游較薄的 transport DTO。

## 7. AGE 協議與 hxm_aesdecrypt：是否應由 Native 接管

### 7.1 上游程式碼能確定的事情

上游 AGE 使用 Common WebView 路線。**Kazumi 的 Dart Resolver 不知道 Ticket、Sign、Time、Version、RequestData、ResponseData、Code 6 或外／內層 AES**。若來源網站先用這些協議取得地址，該工作由網站自身在瀏覽器內執行；Kazumi 觀測它後面產生的媒體 URL 或 HLS body。[U2]、[U5]、[R1]

因此「Native 必須先成功呼叫 hxm_aesdecrypt，才算完成 Kazumi Resolver parity」不是上游的設計要求。上游的契約在解密之後：取得可用媒體 URL。**上游從網頁／網路結果捕捉 HLS 是程式碼確認的機制；AGE 此集實際命中哪個 Hook 則尚未確認。**

### 7.2 B3.5 實際做了什麼

本地 Adapter 固定 yyds host／port 與一個 protocol asset hash；自己讀取 Ticket 等欄位、建立 Go/WASM、固定 ios/wap false、產生 UUID／Params／Sign，發 protobuf POST，解碼回應，再用自行編排的 Code 分支與 MD5／CBC 材料，呼叫 hxm_aesdecrypt 後 JSON.parse。[TVAGEAdapter.swift L9–43、L63–96]

這是協議重現路線。雖然用 JSC 執行加密 helper，仍不是讓完整來源頁面按原有控制流程執行，然後觀察其最終 HLS。固定 asset 執行成功也不能證明所有網頁狀態／分支都對齊。

既有 B3.5 最終證據是：WASM／固定 fixture round-trip 成功，HTTP 200、protobuf Status=1／Code=6；外層得到 384 字元 hex，內層為空，media-json FAIL，沒有媒體 URL、沒有 AGE MPV 播放。[TrackB35](TrackB35.md)；`.validation/b3-5/final-age-and-regression.txt:148–170,1197`。

應重新限定「外層 AES PASS」的意義：Native helper 確認 CCCrypt 成功、PKCS7／UTF-8 輸出可取得，標準 fixture 也通過；但沒有與**同次成功網站執行的中間結果**對照，不能因此確證協議的材料、Code 分支與輸出語義全部正確。[TVJavaScriptDataCodec.swift:47–62](KazumiTVMPVProbe/Application/JavaScript/TVJavaScriptDataCodec.swift)

### 7.3 對 hxm_aesdecrypt 的結論

| 問題 | 審計結論 |
|---|---|
| 是上游 AGE 專用 Resolver 入口嗎？ | 否；未見上游有這個入口，Common Parser 在另一個觀測邊界工作 |
| 來源網站本身可能需要它嗎？ | B3.5 的來源資產研究表明有此呼叫；但不代表所有線路／所有當前回應都應套用同一順序 |
| 方案 A 下還需由 Swift 直接呼叫它嗎？ | 不應預設需要。讓已確認版本的來源協議 JS 負責內部流程，Native 收最終媒體輸出；此函式可能仍在網站腳本內部被用到 |
| 方案 B 下可直接刪掉嗎？ | 不能；須先有成功 trace 證明正確的輸入、狀態、Code branch 及替代運算。現有空字串不足以決定刪除／換函式／多解一層 |
| Code 6 是已確認的 CAPTCHA／登入／瀏覽器缺失嗎？ | 不是；本輪沒有這些證據，也沒有原版同次成功的 Code 6 對照 |
| 下一步是否繼續猜 cipher／key／大小寫？ | 不建議。先確認真正成功路徑及最後媒體輸出的邊界，再決定是否需要重現該層 |

## 8. A／B 比較與明確推薦

| 面向 | A：Apple TV 本機有界頁面 JS／Network／DOM 相容 | B：Provider-specific Swift 協議重現 |
|---|---|---|
| 開發複雜度 | 初期較高；需真正處理 script 次序、frame context、events、DOM 與觀測事件，不能只補函式名稱 | 已知協議範圍可較小；但 AGE 的版本、WASM／crypto、Code 分支及授權未知使成本升高 |
| 維護成本 | 來源 JS 承擔其協議細節；Native 維護 manifest／capability／Hook。仍須跟進不相容的網站 API | 每個供應商分別跟進欄位、算法、版本、Cookie／Token 與回應分支 |
| 相容性 | 可幫助同類來源；**不能保證完整瀏覽器／任意網站** | 只覆蓋已證明的特定協議／線路，成功與失敗較易定位 |
| 安全性 | 攻擊面較大；JSC 沒有已確認的公開硬 CPU／heap 限額，必須 pin／allowlist／fail-closed | Native 不需執行完整網站，攻擊面較小；若仍執行 WASM／JS helper，並沒有消除其資源限制問題 |
| 對其他來源的幫助 | Network body／DOM／frame 的共同觀測能力可復用 | HTTP／Cookie／crypto glue 可復用，供應商業務分支通常不可通用 |
| tvOS 限制 | 可用公開 JSC／Foundation；沒有可直接移植的公開 tvOS WKWebView，DOM/frame 都要真的實作 | Foundation／URLSession／系統 crypto 可用；來源依賴未知瀏覽器狀態時仍可能不可行 |
| 本地現況 | 有 Runtime 底座，缺 page execution 與 media sink；不可宣稱完成 A | B3.5 是偏 B 的 Native 編排＋JSC helper，AGE media-json 未成功 |

**推薦：以 A 的「受限、可驗證的來源頁協議執行＋媒體觀測」作下一階段主線，B 保留為有成功協議證據後的例外適配。不要繼續把 AGE 的手寫 Code 6 解密鏈當成唯一入口。**

理由是上游的通用契約是捕捉媒體輸出，不是將每個網站 cipher 納入 App；目前差距也確實包含尚未接通的 Fetch／XHR／DOM → Native 事件鏈。補齊這個邊界可幫助其他來源，反覆試解某個供應商則不能建立 parity。

這個推薦不等於批准重做完整 WebKit，也不是把現有 B3.5 Adapter 換名字：

- Native 仍負責來源授權範圍、HTTP、Cookie、資源預算、session、取消與 MPV Request；來源的必要協議邏輯由經審查、固定版本的 JS／WASM 承擔。
- Hook 必須在相關頁面／frame script 執行前安裝，結果進入同一個有 origin／session／format 證據的媒體 sink；僅將 URL 放入未被消費的 JS array 不算完成。
- 只實作成功 trace 證明需要的 DOM／frame 能力。若實際需要未支援的 MSE／EME／Service Worker／完整 layout，必須停在 UNSUPPORTED／BLOCKED，不能用假的 isSupported 回傳值假裝具備能力。
- 目標只是取得 URL；所有真正影片與音訊仍由 MPVKit 播放。若可在來源建立播放器之前捕捉已確定的 HTTP 媒體輸出，可避免載入無關 UI／媒體引擎；**能否對 AGE 這樣截取，仍需證據**。
- 未審查的任意遠端 JS 保持禁止。pin／allowlist 不是 CPU sandbox；沒有硬終止機制的風險沒有因本報告而解決。

若最小 A 路徑被證明需要大量瀏覽器引擎能力，應先提交具體缺口與成本，重新由使用者決定是否改採 B；不能在下一輪直接擴成完整瀏覽器或引入外部 Resolver。

### 8.1 公開平台能力核對

本輪只讀 Apple 官方 documentation metadata：JSContext 列 tvOS 9.0+；WKWebView 的平台清單沒有 tvOS。本機 Xcode 27.2 tvOS SDK 也沒有公開 WebKit.framework 目錄／module。這不表示作業系統執行映像永遠沒有任何 WebKit 私有元件，而是不能把 macOS／iOS AppleImpl 作公開 tvOS WebView 直接移植。[Apple JSContext](https://developer.apple.com/documentation/javascriptcore/jscontext)、[Apple WKWebView](https://developer.apple.com/documentation/webkit/wkwebview)

B3.5 已有 Simulator WASM 證據，但本輪沒有做任何真機能力驗證。無論 A 或 B，產品解析都必須獨立在 Apple TV 執行；開發時閱讀原版或後續以原版作對照，不會成為產品執行依賴。沒有 Mac／PC／NAS／LAN helper／遠端瀏覽器／雲端 JS 服務的建議。

## 9. 下一輪具體順序（本輪不實作）

1. **建立同條件的成功對照證據**：指定 AGE 1.6、同番劇／線路／集數、原版 Commit／平台、來源資產 hash、UA／頁面及 iframe origin。先確認原版本次真的成功；只記錄受控欄位及脫敏事件，不記錄 Ticket、Sign、Cookie 或完整簽名 URL。不能以過去 macOS fork 成功替代這次原版證據。
2. **辨認真正命中的捕捉邊界**：區分 Response.text、XHR responseText、video/source 與 request callback；記錄其是否發生在 iframe、前後的必要 script 與回應類型。對 Code 6，先確認成功執行是否真的走同分支。
3. **先接通一個 Native media sink**：在現有實驗已整合的來源 Runtime 內擴充，不新建 PoC。Network body、必要 reader hook、DOM candidate 都提供 origin／frame／generation／格式／HTTP 證據，先用受控 HLS／非媒體資料驗證；保留 mime／URL／錯誤驗證，不放寬為任意 http 字串成功。
4. **依成功 trace 補最小頁面執行**：加入必要 script 次序、DOM/events／MutationObserver 子集及獨立 frame context，先安裝觀測，再執行已審查來源程式。同步列明不支援項目，不一口氣重寫 DOM／CSS／瀏覽器；腳本 manifest 與網路權限由 Native 決定。
5. **移除對手寫解密順序的先驗依賴**：在獨立來源分支比較網站協議輸出與 B3.5 Native 路徑；只有證明新的成功路線才調整 Provider Adapter／fallback 策略。401／CAPTCHA／429、取消和資源限制應立即停止，不被 fallback 洗成重試。
6. **真實媒體驗收**：取得真正 HLS／MP4 等媒體後，交給未修改 MPV；分別記錄 URL 取得、VO／首幀／媒體時鐘與人工音訊／真機結果。回歸 giriGiriLove 2.6、MXdm 2.4 第二線路，不更新規則來混淆結果。

建議可能修改的檔案（僅後續方案，這次一律未動）：TVBrowserBootstrap.swift 的 media reader／observer hook；TVJavaScriptNetworkBridge.swift 的受限 media observation；TVJavaScriptContext 的事件送出／session ownership；TVBrowserEnvironment.swift 的已證實 DOM／frame gaps；TVJavaScriptMediaExtractor.swift 的 sink 消費；TVSourceResolver.swift 的結果分類；TVAGEAdapter.swift 的已驗證角色調整。不要修改 MPV／Metal／AVKit Bridge 或 iOS／Catalyst。

## 10. 尚未確認與需要的證據

| 未確認問題 | 需要的證據；目前不得作的結論 |
|---|---|
| 原版當前是否能播同一集 AGE？ | 原版實際成功 trace；只讀原始碼或相同規則不等於播放 PASS |
| AGE 在 AppleImpl 命中哪個 Hook？ | Native bridge handler 來源、frame origin、Response／DOM 事件；不能直接指定為 Fetch 或 XHR |
| Code 6 真正的解密分支與空字串根因？ | 同版本成功頁面的必要輸入／流程、中間結果的安全比較；本地 fixture round-trip 不能證明 server cipher 對齊 |
| hxm_aesdecrypt 是否為這條回應的正確入口？ | 網站成功執行的呼叫與輸入形態；上游 Dart 沒有提供答案，不能繼續當成已證實前提 |
| 最小 DOM、iframe、WASM、儲存依賴有哪些？ | 必要 script 到媒體輸出的依賴清單；不能把完成幾個 DOM 方法說成瀏覽器相容 |
| HLS 偵測前是否需要 MSE／播放器 library？ | 執行順序、能力檢查與第一個媒體請求；不能因最終畫面是 blob 就聲稱一定需要 MSE，也不能假回傳支援 |
| 所需 Cookie／UA／Referer 是否與 MPV 一致？ | 同一成功請求的脫敏傳輸證據，含 redirect 與 HLS 子資源；不能假定 WebView 的 Cookie 自動移交 MPV |
| JSC 同步執行、WASM 記憶體與強制停止安全性？ | 公開、可驗證的能力與真機測試；目前 pin／timer 不能作硬 CPU／heap 限額的證明 |
| Apple TV 真機能否跑這個最小來源流程？ | 裝置 OS 版本、實際 script／network／MPV 證據；Simulator／SDK build 不代替真機 |

本輪沒有變更這些未完成狀態，也沒有更新 B3.5 的 PASS／FAIL。完成文件後停止，等待架構與下一輪範圍確認。

## 原始碼索引

以下連結全部固定到實際研究 Commit；本地檔案以本報告上文所列行號為準。

- [U1] `lib/pages/video/video_controller.dart`：集數與來源解析／播放器交接。
- [U2] `lib/services/video_source/webview_video_source_service.dart`：Headless resolver service、串行／取消／結果。
- [U3] `lib/services/video_source/video_source_service.dart`：VideoSource、IVideoSourceService。
- [U4] `lib/webview/video/video_webview_controller.dart`：event 與平台 Factory。
- [U5] `lib/webview/video/impl/video_webview_apple_impl.dart`：Apple UserScripts／handlers。
- [U6] `lib/webview/video/impl/video_webview_impl.dart`：Generic injection／iframe／poll／request callback。
- [U7] `lib/utils/media.dart`：Legacy query URL 提取。
- [U8] `lib/plugins/plugins.dart`：規則預設／共用 RuleEngine 入口／Headers。
- [U9] `lib/services/plugin/rule_engine.dart`：Search／Chapter 策略。
- [U10] `lib/services/plugin/xpath_rule_strategy.dart`：XPath 章節提取。
- [U11] `lib/plugins/api_rule_config.dart`：缺省 RuleMode。
- [R1] KazumiRules AGE.json；[R2] README 的 API／Legacy 說明。

[U1]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/pages/video/video_controller.dart#L418
[U2]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/services/video_source/webview_video_source_service.dart#L25
[U3]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/services/video_source/video_source_service.dart#L15
[U4]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/webview/video/video_webview_controller.dart#L96
[U5]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/webview/video/impl/video_webview_apple_impl.dart#L204
[U6]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/webview/video/impl/video_webview_impl.dart#L156
[U7]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/utils/media.dart#L6
[U8]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/plugins/plugins.dart#L80
[U9]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/services/plugin/rule_engine.dart#L36
[U10]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/services/plugin/xpath_rule_strategy.dart#L153
[U11]: https://github.com/Predidit/Kazumi/blob/66caffa212ef152f6420c869bca9aaefc17c3b3c/lib/plugins/api_rule_config.dart#L1
[R1]: https://github.com/Predidit/KazumiRules/blob/f2cc4121d10f5cf247d2e92cf933a085caa59950/AGE.json
[R2]: https://github.com/Predidit/KazumiRules/blob/f2cc4121d10f5cf247d2e92cf933a085caa59950/README.md#L10
