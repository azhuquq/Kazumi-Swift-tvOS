# B3.4 — tvOS Source Compatibility Expansion

日期：2026-12-03。分支 `feature/tvos-source-compatibility`，由已推送 B3.3 checkpoint `a5798e5b526d18918e90920df1cc5c94f7872915` 建立。未 Commit／Push，未重置工作區；原有 45 個未追蹤診斷檔保留。完整機器可讀結果見 [SourceCompatibility.json](SourceCompatibility.json)。

## 結果摘要與驗收範圍

- 已實際盤點 App 安裝的 **17** 個規則，沒有安裝／更新規則湊數。
- 端到端 PASS 從基線 **1 → 2**：原 giriGiriLove 2.6，新增 **MXdm 2.4 第二條線路**。
- 最終狀態：**2 PASS、10 PARTIAL、5 FAIL**。這是本次樣本結果，不是所有番劇／所有線路的永久保證。
- 樣本優先《学生会也有洞》；搜尋無結果時才嘗試《脑洞学生会》《葬送的芙莉莲》。每個匹配條目只測前四條線路的第一集，成功後停止。aafun 命中的是《葬送的芙莉莲 第二季》，不混成同一番劇的成功。
- 只有取得媒體 URL，並在 tvOS Simulator 真實視窗的 CAMetalLayer 上讓既有 MPV core 產生 playback-restart/vo-configured/影片尺寸，且 time-pos 前進超過 0.6 秒，才計端到端 PASS。
- 這是 App-hosted XCTest 直接執行既有 RuleEngine → 新靜態適配 → 原 MPV 的整合測試，不是假的 AVPlayer 播放，也不是 Remote UI 驗收。畫面由 MPV Metal view 承載；沒有把程式測試算作 Native Scrubber PASS。
- 實體 Apple TV：**NOT TESTED**；人工喇叭聽證：**NOT TESTED**。AudioUnit 初始化／MPV 音訊狀態不等同人工聽證。

## Source Compatibility Matrix

HTTP 欄表示測試請求能否被最終 MPV 媒體端接受，**不表示已驗證帳號登入、全部 Cookie 流程或所有 HLS 子資源的授權政策**。未進入的階段標 NOT TESTED；沒有將任何未證明依賴瀏覽器的失敗直接標為 UNSUPPORTED。

| 來源／版本 | Search | Episodes | Media URL | HTTP／Headers | MPV | 整體 |
|---|---|---|---|---|---|---|
| 7sefun 1.3 | PASS | PASS | FAIL | NOT TESTED | NOT TESTED | PARTIAL |
| aafun 1.2 | PASS | FAIL | NOT TESTED | NOT TESTED | NOT TESTED | PARTIAL |
| akianime 1.4 | PASS | PASS | PASS | PARTIAL | FAIL | PARTIAL |
| ezdmw 1.2 | FAIL | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | FAIL |
| DM84 1.4 | PASS | PASS | FAIL | NOT TESTED | NOT TESTED | PARTIAL |
| baimao 1.0 | PASS | PASS | FAIL | NOT TESTED | NOT TESTED | PARTIAL |
| dalvdm 1.2 | FAIL | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | FAIL |
| LMM 2.3 | FAIL | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | FAIL |
| giriGiriLove 2.6 | PASS | PASS | PASS | PASS | PASS | PASS |
| moonci 1.1 | PASS | PASS | FAIL | NOT TESTED | NOT TESTED | PARTIAL |
| mgnacg 1.2 | PASS | PASS | FAIL | NOT TESTED | NOT TESTED | PARTIAL |
| sorani 1.0 | PASS | PASS | FAIL | NOT TESTED | NOT TESTED | PARTIAL |
| xfdmneo 1.1 | FAIL | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | FAIL |
| MXdm 2.4 | PASS | PASS | PASS | PASS | PASS | PASS |
| mutefun 1.4 | FAIL | NOT TESTED | NOT TESTED | NOT TESTED | NOT TESTED | FAIL |
| xfdmnext 1.1 | PASS | PASS | FAIL | NOT TESTED | NOT TESTED | PARTIAL |
| AGE 1.6 | PASS | PASS | FAIL | NOT TESTED | NOT TESTED | PARTIAL |

## 各來源失敗位置與新增支援

- **7sefun 1.3**：MacCMS encrypt=2 解出的是 LMM 播放页而非媒体；已跟进固定页面，后续没有已支持的静态媒体字面量。两条线路均未取得媒体，专用协议待研究。
- **aafun 1.2**：规则可搜索到《葬送的芙莉莲 第二季》，但 XPath 章节结果为零；当前目录规则标有 deprecated，未自动替换已安装 1.2。
- **akianime 1.4**：第一线路的 player_aaaa.url 是不透明 YDY 标识；第二、三线路可提取 HLS，但 MPV 分别收到 CDN HTTP 404，不是 WebKit 缺失。
- **ezdmw 1.2**：三个样本关键词均没有匹配结果；不能据此证明站点其他番剧全部不可用，详情与媒体未测。
- **DM84 1.4**：播放页有固定 hhplayer iframe，跟进后无可识别静态媒体；三条线路均未解出最终 URL，供应商协议待验证。
- **baimao 1.0**：播放页 hm_playfram.src 为空，引用外部 hm_pck.js 并调用 setPlayFrm("hm_playfram")；页面无静态 video/source URL。外部脚本本轮未成功取得，动态填充协议尚未验证，不能断言一定需要完整浏览器。
- **dalvdm 1.2**：搜索请求 HTTP 403；未绕过反爬或假定此错误必然需要浏览器。
- **LMM 2.3**：规则配置的搜索接口 HTTP 404；未猜测或自动更换域名/规则。
- **giriGiriLove 2.6**：cht 首集真实 HLS，由 MPV gpu-next/audiounit 播放并前进，回归通过；人工听音与真机未验收。
- **moonci 1.1**：player_aaaa 指向 next.xifanacg 页面；已跟进静态跳转，目标前端没有支持的静态媒体字段，专用 API 待分析。
- **mgnacg 1.2**：player_aaaa encrypt=2 内容按 Base64 解码后不是 UTF-8 URL；不是标准 MacCMS Base64→百分号解码，进一步供应商变换未实现。四线路未取得媒体。
- **sorani 1.0**：Svelte 服务端数据有 episodeId/playLines，但 playUrl 与 playPermission 为 null；现有规则只返回播放页，需要进一步验证播放权限/地址 API。未证明必须登录或 WebKit。
- **xfdmneo 1.1**：搜索 HTTP 500，属于服务端请求失败；未进入章节/媒体。
- **MXdm 2.4**：公开 Artplayer 配置中为静态 HLS 字面量；第一线路 CDN HTTP 403，第二线路 bfikuncdn.com 实际 MPV 播放成功，不能将全部线路都标 PASS。
- **mutefun 1.4**：搜索接口 HTTP 404，后续阶段未测试。
- **xfdmnext 1.1**：现有 Supabase 章节 API 返回 sources/episode IDs，没有媒体 URL；Next 页面数据也未提供支持的直链，播放 RPC 待验证。没有复制公开规则中的 apikey 到报告。
- **AGE 1.6**：1.6 加载、搜索《脑洞学生会》、5 线路共 38 集正常。首线路首集 iframe HTTP 200，外部脚本使用 application/x-protobuf、Ticket/Time/Version/Sign、RequestData/ResponseData 与加解密。阻塞在该 HTTP 协议的构造/响应还原，未请求/解码成功，不等于证明必须 WebKit。

## AGE 1.6 的具體阻塞

指定首線首集：《学生会也有洞》→ AGE《脑洞学生会》→ `/play/20260293/1/1`。

1. 實際讀到已安裝 AGE **1.6**；共享 XPath 搜尋、5 條線路／38 個章節項正常（不同線路集數不同）。
2. 播放頁 HTTP 200，發現固定 iframe；`yyds.wuzhoupai.com:8443` iframe 同樣 HTTP 200。
3. iframe 僅提供 `Api`、`Ticket`、`Time`、`Version`、`Vurl`、`PlayConfig`，沒有可直接交給 MPV 的 video/source URL。
4. 只讀檢查外部腳本，實際看到 jQuery AJAX、`application/x-protobuf`、`RequestData`／`ResponseData`、`Video-Parse-Time`／`Version`／`Sign`／`Ticket` 以及 protobuf 解碼及加解密呼叫。這不是單純 percent/Base64 URL；取得 HTML 並不等於完成解析服務請求。
5. **本輪沒有成功構造該 RPC、取得其成功回應或還原媒體 URL，沒有交給 MPV。** 第一個缺口是供應商 HTTP 協議，不是搜尋或 iframe HTTP 讀取。

純資料加解密、protobuf 與 HTTP 理論上不必有 DOM；但尚未驗證其簽章、時效、二進位格式與服務端限制，不能宣稱 JavaScriptCore 已能解決 AGE，也不能宣稱它一定需要 WebKit。播放器腳本中的 localStorage 使用可見於觀看進度讀寫，不能把「出現 localStorage」當成媒體 RPC 必需的證明。

要支援此路線需要獨立研究該供應商協議及可維護的適配設計；沒有在本輪執行完整遠端腳本、做 DOM shim、引入瀏覽器或複製第三方播放器程式。原頁與腳本只作本機私有調查，未作測試 fixture 或納入版本控制；Ticket／簽章值不在報告與矩陣中。

## 實作與業務復用

共享 `Plugin`、`RuleEngine`、`ApiRuleStrategy`、`XPathRuleStrategy`、`RuleHTTPClient` 沒有改動。HTTP/API/XPath 的搜尋與章節仍執行原邏輯與原規則格式。

新增 `Application/TVStaticMediaResolver.swift`，承接原 `TVBusiness.swift` 同名靜態適配器，以便獨立測試；不是第二套規則引擎：

- 既有 video/source／iframe 與 MacCMS JSON 字面量能力保留。
- 從一層 iframe 改為最多六個靜態導航步驟，限制循環、頁面大小與候選數量。
- MacCMS JSON 的百分號與 Base64（包括缺省 padding）解碼後若指向另一播放頁，繼續解析，沒有把 HTML URL 假裝成媒體。
- 有限識別 Artplayer／DPlayer 設定與 hls.loadSource 等位置的**靜態 URL 字面量**。不求值函式、模板、fetch 或任意 JS；排除註解、字串中的範例與字串拼接表達式。
- 支援 JSON 中明確 url/src/file/playUrl/videoUrl 資料，未知副檔名需 HTTP MIME 證據才當媒體。
- 原 query 先分欄位、再解碼欄位值，保留巢狀簽名媒體 URL 的 `&...`，避免整條 URL 先 decode 導致 query 被拆散。
- 新媒體請求仍交給未修改的 `TVPlaybackRequest` 與原 MPV，沒有更動 Router、AVKit Bridge 或 Core 初始化／渲染。

新增 `Application/TVMediaPageClient.swift`，取代原 `TVRuleDiagnostics.swift` 內不接收回應 Cookie 的頁面適配：

- 每次解析一份記憶體 Cookie jar，取得初始已匹配的既有 Cookie，接收最終回應及 Redirect 的 Set-Cookie；不寫回登入儲存或 UserDefaults。
- 新 Set-Cookie 依 Native Cookie 規則處理 Domain／Path／Secure／Max-Age（初始舊 Cookie 沿用原儲存庫語義）；同站下一個 iframe 與最終媒體請求取得匹配 Cookie。
- 跨 origin Redirect 清除 Authorization、Cookie 與其他非白名單自訂頭，再依目的 URL 選 Cookie；同 origin 保留自訂授權頭。
- UA 與顯式 Referer 保留；未指定 Referer 時使用上一個實際播放頁，包含重定向後的最終頁。
- 使用 URLSession async bytes；影片 MIME／HLS MIME／已知媒體副檔名重定向確認後取消探測 body，不為辨識 URL 先下載完整影片。HTML／JSON 有 2 MiB 上限。
- HTTP 401、CAPTCHA 挑戰、其他 HTTP 失敗、大小／循環限制分別回報，不掩飾成空列表。

**Cookie／Headers 能力邊界**：共享 RuleHTTPClient 的 API／XPath 歷史 Cookie 行為沒有改寫，包括 XPath 章節請求原本不自動帶 Cookie，以及共享規則請求不接收新 Set-Cookie。新 jar 是播放頁解析範圍。現有 MPV 仍以 http-header-fields 傳 Headers，並非新的按域 Cookie jar；沒有聲稱跨 origin HLS 子清單／Segment／Key／MAP 能安全地各自取得不同憑證。若來源需要這種政策，需另案設計 MPV 的 scoped Cookie 輸入，不能直接以通用 Cookie 頭保證支援。未建立 HLS Proxy。

## JavaScript／瀏覽器能力分類

| 能力 | 公開能力及本輪結果 |
|---|---|
| JSON、URL percent/Base64、固定 JS URL 字面量 | Foundation／Fuzi 純資料解析，已測；不執行網頁腳本 |
| 純 JavaScript 計算 | tvOS 公開 JavaScriptCore 的 JSContext 可用；Simulator 測試固定 JSON.parse 表達式成功。未把遠端混淆播放器腳本放進 App 執行 |
| DOM／document／動態 iframe | JSContext 沒有 document；固定 iframe 可 HTTP 跟進，執行 DOM 產生的新 URL 未實作 |
| Fetch／XHR | 純 JSContext 沒有 fetch/XMLHttpRequest；已知 HTTP 協議可用 URLSession，但須理解請求／授權／回應，不能自動模擬瀏覽器 |
| localStorage | 純 JSContext 沒有此 API。進度資料可另做原生儲存，但未證明任何來源登入協議可因此移植 |
| MSE／blob URL | 純 JSContext 沒有 MediaSource。blob 不是可直接交給 MPV 的 HTTP URL；單元測試明確拒絕 |
| CAPTCHA／Browser Login | 不處理、不繞過，不把 HTTP 200 或 Cookie 存在當成完成驗證 |

Apple 的 [JSContext 公開文件](https://developer.apple.com/documentation/javascriptcore/jscontext) 列出 tvOS 9.0+。本輪實際編譯與 Simulator 測試亦確認 JSContext 可用，並確認 document/fetch/XMLHttpRequest/localStorage/MediaSource 均為 undefined。這不等同完整瀏覽器。

## 測試與原始證據

原有本地 MP4、MPVKit 版本與渲染配置未改；沒有建立新 PoC 或 UI Automation Framework。只新增 App-hosted XCTest Target 與兩個測試 Scheme，既有 App／UI 測試 Scheme 不變。

- `TVSourceCompatibilityTests`：**16 個**受控測試。包含既有 API／XPath 解析、共享 RuleHTTPClient 實際送出 JSON／UA／Referer／Authorization／Cookie、自訂頭同站保留／跨站移除、Set-Cookie、Path 隔離、過期刪除、固定 iframe／data-src、HTTP Redirect、未知副檔名、HLS MIME、MP4／TS／簽名 query、MacCMS 編碼、靜態 Artplayer、拒絕動態 JS／註解／拼接、AGE 不透明配置、CAPTCHA 與大小／循環上限。
- 基線 live audit：17 個規則，原解析器只有 giriGiriLove MPV PASS。
- 擴充後 live audit：17 個規則，最多四線首集，giriGiriLove／MXdm MPV PASS。
- 最終精簡回歸：只重跑 giriGiriLove／MXdm，兩者再次實際播放。giri：time=0.938833、duration=1420.096492、gpu-next／audiounit；MXdm 第二線：time=0.8、duration=1455.32、gpu-next／audiounit；均有首幀與從初次 ready 後前進 >0.6 秒檢查。
- 各場結束都呼叫原 stop，保留 Core destroyed 與 layer detach 順序日誌，沒有新增播放器 stop holder。
- Simulator arm64 編譯／測試成功；generic tvOS Device arm64 App **BUILD SUCCEEDED**，未部署真機。

日誌位於 `.validation/b3-4/`：`baseline-audit.txt`、`route-audit.txt`、`final-unit-tests-v3.txt`、`final-verified-regression.txt`、`final-simulator-build.txt`、`final-device-build.txt`。`runtime-evidence.txt` 為脫敏關鍵事件，`baseline-source-matrix.json`／`source-matrix.json` 為逐來源結果。完整 build/runtime 日誌可能含本機路徑或媒體地址，保持本機忽略，不應整包公開；可公開矩陣不含規則 token、Cookie、Headers 或完整媒體 URL。沒有收集新的 Remote 操作截圖，不把自動化 render/readback 當成人工畫面／音訊驗收。

## 可重複執行

```sh
xcodegen generate --spec tvos/project.yml --project tvos
xcodebuild test -project tvos/KazumiTV.xcodeproj -scheme KazumiTVSourceTests \
  -destination 'platform=tvOS Simulator,id=594537D4-94B9-4AD8-90E3-38BAD9651D5B' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath tvos/.validation/DerivedData-b3-4 \
  -only-testing:KazumiTVSourceTests/TVSourceCompatibilityTests \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

Live audit 必須由使用者明確選 `KazumiTVSourceAudit` Scheme（帶 KAZUMI_SOURCE_AUDIT=1），並在 App 保留已安裝的 17 規則；普通測試 Scheme 會跳過網路 audit。完整來源盤點使用 `-only-testing:KazumiTVSourceTests/TVSourceLiveTests/testInstalledSources`；兩個已驗證來源回歸使用 `.../testVerifiedPlaybackSources`。沒有以網路失敗讓所有測試假綠：live test 的 TEST SUCCEEDED 表示盤點執行完成，真正來源結果由 JSON 的每階段／overall 判定。

Device 編譯命令：

```sh
xcodebuild build -project tvos/KazumiTV.xcodeproj -scheme KazumiTVMPVProbe \
  -destination 'generic/platform=tvOS' \
  -clonedSourcePackagesDirPath tvos/.validation/SourcePackages -skipPackageUpdates \
  -derivedDataPath tvos/.validation/DerivedData-b3-1-device \
  CODE_SIGNING_ALLOWED=NO ARCHS=arm64 ONLY_ACTIVE_ARCH=YES
```

## 修改檔案與下一步

- `Application/TVBusiness.swift`：移出原靜態解析器，其頁面／Store 業務不改。
- `Application/TVRuleDiagnostics.swift`：保留規則診斷與章節服務；移出頁面 HTTP 適配。
- `Application/TVStaticMediaResolver.swift`、`Application/TVMediaPageClient.swift`：上述靜態解析與 HTTP/Cookie 擴充。
- `KazumiTVSourceTests/TVSourceCompatibilityTests.swift`、`TVSourceLiveTests.swift`：受控回歸與 opt-in 實際來源盤點。
- `project.yml`：只加來源測試 Target／Schemes，原 App Bundle ID、Signing、Team、Entitlements、MPVKit/Fuzi 固定版本不變。
- `SourceCompatibility.json`、本記錄、`README.md` 與測試 README。

下一輪應先決定是否針對 AGE 的 protobuf／簽章協議做專用、可維護的公開 HTTP 適配分析；另優先調查 sorani／xfdmnext 的明確播放 API，以及 aafun 過期章節規則。需要帳號／CAPTCHA 的來源保持邊界。未開始 Native Scrubber、PiP、AirPlay、Now Playing 或播放器 UI 改造。本輪停止，不自動進入下一階段。
