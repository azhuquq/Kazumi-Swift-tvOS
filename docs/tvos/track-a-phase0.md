# Track A Phase 0：WebView 依賴與規則能力分析

分析日期：2026-12-02。Kazumi 基線：`df8db17a`（3.1.4）。開發分支：`feature/tvos-phase0-mpv-validation`。

本階段完成原始碼依賴分析與本地樣本分類；沒有建立 WebKit PoC、執行 Runtime probe、請求來源網站、安裝 App 或進行 Phase 2 整合。Track B 的 MPVKit 驗證獨立進行，不以此報告或 WebKit 成敗作為前置條件。

## 1. 工作區與範圍

- 修改前主流程檢查工作區乾淨，從 `main` 建立上述 Feature Branch。
- 本工作項再次確認分支與乾淨狀態；未找到適用的 `AGENTS.md`。
- 本工作項只新增本報告；不更動 `ios/`、Bundle Identifier、Signing、Entitlements、Git Remote 或現有設定，不建立 Commit。
- 已閱讀 WebView、規則策略、網路、Cookie、登入、播放器與下載相關程式碼；本地具名來源樣本只有 `testdata/kazumi-seed-rules.json` 一筆。測試程式中的合成規則不能代表真實站點相容性。
- 行號對應上述 Kazumi 基線。下列原始碼位置以 repository-relative path 表示，便於後續同步。

## 2. 主要依賴關係

```text
規則搜尋／章節
  RuleEngine
    ├─ ApiRuleStrategy → JSON／RestrictedJSONPath
    ├─ XPathRuleStrategy → Fuzi／libxml2
    └─ RuleHTTPClient → URLSession／PluginCookieStore／代理策略

搜尋遭遇驗證
  PluginSearchService.makeCaptchaFlow
    → CaptchaFlow → CaptchaVerificationService → CaptchaWebView
    → 收割 HTML、Cookie、UA → 優先解析收割 HTML，否則重新搜尋

一般章節播放
  PlayerController → VideoSourceWebView → 媒體 URL
    → MPV 播放請求（URL、Referer、UA、Cookie、代理）

下載前解析
  DownloadCenter → EpisodeMediaResolver → VideoSourceWebView
    → DownloadEngine

規則登入
  RuleLoginScreen → 持久 WKWebsiteDataStore
    → PluginCookieStore；之後解析 WebView 可重用同一持久網站倉庫
```

MPV 播放核心本身不需要瀏覽器。是目前播放協調與地址取得流程把 WebView 帶進依賴圖；不能為了編譯直鏈播放器而包含整個 `PlayerController`。

| 原始碼位置（均在 `ios/Runner/NativeApp/` 下） | 已確認內容 | 未來 tvOS 邊界 |
|---|---|---|
| `Features/Plugins/Engine/RuleEngine.swift:31,116` | 搜尋與章節各自選擇 API／XPath，經 HTTP executor 執行 | 可保留；解析資料不等於已可播放 |
| `Features/Plugins/Engine/RuleEngine.swift:96,202` | 搜尋驗證頁判斷與收割 HTML 回用；API／POST 不適用 HTML 快路徑 | 保留錯誤語義；驗證後端另接 |
| `Features/Plugins/Service/PluginSearchService.swift:301` | Foundation／Observation 服務直接建立具體 `CaptchaFlow` | 之後需要隔離此擴充，不原樣引入 WebKit 依賴 |
| `Features/Player/PlayerController.swift:74,189,297` | 持有嗅探器；有顯式 directMediaURL 快路徑；一般章節仍呼叫 WebView | MPV compile harness 不引用此 Controller |
| `Features/Download/EpisodeMediaResolver.swift:43,87` | 每次解析建立獨立嗅探器，配置登入狀態後載入；取消／逾時清理 | 不是純 HTTP 媒體 resolver |
| `Features/Plugins/Views/RuleLoginScreen.swift:107,176` | 持久網站倉庫，登入後保存相對於基線變更的 Cookie 與 UA | 不把 Cookie 存取成功等同登入成功 |

## 3. 媒體解析器需要的實際能力

`Features/WebView/VideoSourceWebView.swift` 的能力要求如下：

| 位置 | 現有行為 | 能力要求／限制 |
|---|---|---|
| `:83` | configuration、persistent/non-persistent data store、JavaScript、user content controller | 不只是建立一個 UIView；需網站資料與 WebContent 程序 |
| `:114,169` | 根據登入 Cookie／UA 選持久倉庫，導航前注入 Cookie 並對齊 UA | Cookie 與 UA 一致性、非同步完成順序 |
| `:244` | document-start 訊息橋與靜音，document-end 移除 iframe lazy loading | 注入時序、所有 frame 與 DOM 操作 |
| `:263,412` | legacy parser 在 document-end 讀 iframe src | 目前靠瀏覽器讀 DOM；若原始 HTML 已含固定 src，可另做靜態解析 |
| `:425` | modern parser hook `Response.prototype.text`，辨識 `#EXTM3U` | **不是直接 hook `window.fetch`**；只有頁面以該 text 方法消費回應時才看得到，不能涵蓋所有 Fetch |
| `:440` | hook XHR open，在 load 時讀 responseText | 僅 responseType 為空或 text；不是通用二進位攔截 |
| `:458` | video/source 掃描與 MutationObserver | JS 執行後新增節點；明確略過 blob URL |
| `:598,617` | script message handler 與弱引用轉發 | 回呼、生命週期、移除 handler、避免循環持有 |

`MediaUtility.swift:25` 的 query 解碼本身只需要 Foundation；但其輸入若是 JS 生成的 iframe src，就仍然需要先取得執行後 DOM。`:40` 的 m3u8/mp4 正則是既有啟發式判定，不是媒體可播放性或完整 URL 類型驗證。

URLSession 可以處理 HTTP、重導、標頭和明確的請求協定，不能代替 DOM、頁面事件、iframe、瀏覽器儲存和完整網頁 JavaScript 環境。即使有獨立 JavaScript 引擎，也不會自動得到這些瀏覽器能力。

## 4. CAPTCHA 與登入

`Features/Plugins/Model/AntiCrawlerConfig.swift:12` 定義三類驗證；`:28` 起的模型提供 XPath、偵測條件與自訂腳本，不是完整的 HTTP 驗證端點描述。

| 類型 | 目前執行方式 | 純 HTTP 替代條件 |
|---|---|---|
| 圖片驗證碼 | `CaptchaWebView.swift:285` 取得圖片；`:113` 找 input、設定 value、發 input/change event、click button | 必須另行確認圖片端點、token、Cookie、提交格式與通過條件；現有 XPath 不足以通用重建 |
| 自動點擊 | `CaptchaWebView.swift:410` 執行 DOM 點擊並監測狀態 | 僅當站點協定可明確重建，不能假設點擊等同單一 GET/POST |
| 自訂 JavaScript | `CaptchaWebView.swift:476` 注入並提供完成／失敗橋 | 若依賴 document/window/事件就需要瀏覽器；算法獨立性需逐腳本分析 |

`CaptchaFlow.swift:81,128` 負責狀態與提交逾時，仍綁定具體服務。`CaptchaVerificationService.swift:162` 在成功或取消的收尾路徑取得 HTML、Cookie、UA；`PluginSearchService.swift:301` 再嘗試 HTML 解析或重搜。

Cookie 的實際取得是 `CaptchaWebView.swift:150` 的 `httpCookieStore.allCookies()`，不是單純 `document.cookie`；所以不能誤稱目前一定讀不到 HttpOnly Cookie。然而它再串成 name=value 字串交給 Store 時，會丟掉原始 Cookie 屬性。

`VideoSourceWebView.swift:78` 明確指出登入態還可能在 localStorage／IndexedDB；目前是共用 `.default()` 倉庫取得這些狀態，沒有跨裝置匯出／還原 token 的協定。Runtime Cookie probe 通過並不保證 localStorage、IndexedDB 或登入功能通過。

## 5. Cookie、Referer 與 UA 的既有語義

| 位置 | 實作事實 | 移植時的影響 |
|---|---|---|
| `Features/Plugins/Network/RuleHTTPClient.swift:33` | ephemeral session，關閉自動 Cookie 接受與寫入 | 不能假設 Set-Cookie 自動進入 PluginCookieStore |
| 同檔 `:53` | 依規則及 URL 取得 Cookie；有驗證 Cookie 時對齊已記錄 UA | HTTP／網頁／播放器需維持同一會話上下文 |
| 同檔 `:61` | 預設 Referer 為 baseUrl/，規則 request headers 可覆蓋；verified UA 最後覆蓋 | 區分網頁導航標頭與 API／媒體標頭 |
| `Features/Plugins/Engine/XPathRuleStrategy.swift:81,111` | XPath 搜尋 includeCookies=true；章節請求保留預設 false | 不能假設搜尋、章節和 API 具有相同 Cookie 行為 |
| `Features/Plugins/Engine/ApiRuleStrategy.swift:36` | API prepared request includeCookies=true | 配置為 API 仍可能需要先取得登入 Cookie |
| `Features/Plugins/Service/PluginCookieStore.swift:18,123` | Cookie 儲存 name/value/domain/path/isSecure；Cookie 與 UA 寫入 UserDefaults | 檔頭「僅進程內有效」註解已過時；不是完整瀏覽器 Cookie 模型 |
| 同檔 `:177` | 發送前依 domain、path、Secure 過濾 | 沒有保存 expiry、HttpOnly、SameSite、host-only 語義，不宣稱等同完整瀏覽器會話 |
| `Features/WebView/VideoSourceWebView.swift:123` | 重新建立 HTTPCookie 時映射 name/value/domain/path | 此處沒有映射 isSecure；應列為後續會話驗證項，不在 Phase 0 改動 |
| `Features/Player/PlayerController.swift:669,699` | 登入 UA 優先，取得來源 Referer 與目標 Cookie | 解析成功後仍須傳遞完整播放請求 |
| `Features/Player/MPVEngine.swift:472` | UA、Referer 走 MPV 選項；Cookie 走 http-header-fields | MPV 不需要持有 WebView 物件 |

這些是目前實作語義與適配風險，不是本次確認的 iOS 功能故障。本輪不做不相關修正。

## 6. 規則能力分類與本地樣本

規則必須分開記錄 search／chapter／media／authentication，使用「靜態已確認、執行已驗證、未知」三種證據等級，不給整條規則單一相容結論。

| 規則行為 | HTTP/API/XPath 可完成的部分 | 需要瀏覽器或仍未知的部分 |
|---|---|---|
| API JSON 搜尋、章節 | 原有 template／JSONPath／delimited parser | API 的驗證需求；章節 URL 是否其實為播放頁 |
| 回傳 HTML 已含結果／連結 | Fuzi XPath | HTML 若只是 JS 空殼則不夠 |
| 可直接播放的媒體 URL | 請求、標頭、重導與 MPV | 有效期、授權、格式、CDN 及分片請求仍需驗證 |
| 固定 iframe query 已含媒體 | 靜態 HTML／URL query 解析 | 動態 iframe 的建立與後續頁面 JS |
| 動態 DOM／Fetch／XHR | 已知協定可個別重建 | 泛用網頁執行依賴 WebKit；現有嗅探本身也不涵蓋全部網路 |
| CAPTCHA／网页登录 | 已取得 Cookie 後部分請求可復用 | CAPTCHA 狀態、瀏覽器指紋、IP 綁定、localStorage／IndexedDB |
| blob／MSE | 不把 blob 字串當 MPV 可讀媒體 | PoC JS probe 不等於支援 MSE 或 DRM；本次不研究串流擷取 |

本地 seed 規則的逐階段結果：

| 規則與版本 | 搜尋 | 章節 | 媒體 | 驗證／登入 | 證據 |
|---|---|---|---|---|---|
| giriGiriLove 2.6（rule API 9） | 靜態已確認：GET JSON API，`$.info.rows[*]` | 靜態已確認：GET JSON API，從 `vod_play_url` 以分隔符拆集 | **未知**：沒有伺服器回應樣本，不能確認每集為直鏈或播放頁 | 未設定 antiCrawlerConfig；執行時是否挑戰仍未知 | `testdata/kazumi-seed-rules.json:1` |

該 seed 的 `useWebview=true` 與 `useLegacyParser=false` 不足以判定最終需要瀏覽器。`Plugin.swift:23` 將 useWebview 標為歷史相容欄位。`:43` 的 searchMode/chapterMode 只描述資料解析階段。API chapter 的 `episodePage`（`ApiRuleStrategy.swift:271`）甚至可以將原值映射成網頁 URL。

`PlayerController.swift:189` 有顯式 directMediaURL 快路徑，但 `:297` 的一般章節路徑仍導向網頁嗅探。必須區分「來源在技術上可直取」與「當前 Controller 實際使用 WebView」。本次不對來源網站發送請求、不使用使用者登入資料，不聲稱任何真實來源已通過 tvOS 播放驗收。

未涵蓋所有遠端規則目錄與使用者已安裝規則；這些是後續採樣清單，不是本階段已證明相容的來源。

## 7. Orbrisa 技術與授權檢查

參考版本固定為 `cd0efa325872abd26007602e6b228df47d81f6c8`。此節依本次對話前一輪已完成的 pinned source／完整 tree／repository metadata 閱讀，未下載、複製或移植其程式碼；本工作項重試 raw 網頁讀取未成功，不將失敗當成內容更新。

授權證據：完整 tree 沒有 LICENSE／COPYING，repository metadata 的 license 為 null；README 沒有一般程式碼重用授權。第三方聲明列 VLCKit LGPL 與 tvOSBrowser 衍生來源，不授予 Orbrisa 自身程式碼重用權。結論是「未找到明確授權」，不是宣告不存在其他權利人協議。後續採自行撰寫的最小 PoC；如需移植原碼，先取得適用授權並核對上游來源，不只保留作者姓名。

- [README 與專案限制](https://github.com/fdm96/Orbrisa/blob/cd0efa325872abd26007602e6b228df47d81f6c8/README.md)
- [第三方聲明](https://github.com/fdm96/Orbrisa/blob/cd0efa325872abd26007602e6b228df47d81f6c8/THIRD_PARTY_NOTICES.md)

技術證據（只描述行為，不帶入實作）：

| Orbrisa pinned 原始碼 | 做法 | PoC 判斷 |
|---|---|---|
| [BrowserWebView.m:21](https://github.com/fdm96/Orbrisa/blob/cd0efa325872abd26007602e6b228df47d81f6c8/Orbrisa/BrowserWebView.m#L21) | dlopen 系統 WebKit，探測 Runtime 類別 | 可參考實驗路線；存在類別不代表子程序正常 |
| 同檔 `:1200,1223` | 動態取得 configuration／view 類別，以 typed objc_msgSend 建構 | 需驗證 ABI、ARC、回呼與主執行緒 |
| 同檔 `:1088,1277` | 動態建立 UserScript、加入訊息 handler protocol | 每項 probe 獨立驗證 |
| 同檔 `:345` | Debug 專用私有網站資料儲存配置 | 不當作預設依賴；不能推論 Release 儲存可靠 |
| 同檔 `:394` | 額外私有媒體 preferences | 本階段與基本 PoC 都不需要 |
| 同檔 `:1687,2094` | 同步包裝會推進 RunLoop 等待 JS／Cookie 回呼 | 自行實作應使用非同步、取消、逾時，避免重入 |
| [WebCore shim](https://github.com/fdm96/Orbrisa/blob/cd0efa325872abd26007602e6b228df47d81f6c8/Orbrisa/WebCoreNSURLSessionTaskTransactionMetrics%2BAddPrivacyStance.m) | Runtime 補入系統內部類別方法 | 不預先加入；若基本功能失敗先報告 |

NSClassFromString、objc_msgSend、dlopen 本身可用，不會使 tvOS 未公開的 WebKit 介面變成公開 API。Apple 審核 2.5.1 要求公開 API；2.2 同樣要求 TestFlight beta 符合審核規範。因此 Runtime 分支不作為已具備 App Store／TestFlight 發布資格的方案。[Apple App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/#software-requirements)。

## 8. Phase 0 驗收與下一階段

| 驗收項 | 結果 |
|---|---|
| 找出 WebView 直接與間接依賴 | 完成，見第 2 節 |
| 區分 HTTP/API/XPath 與 JS／DOM／Cookie／儲存 | 完成靜態分析，見第 3–6 節 |
| 具名本地規則逐階段分類 | 完成一筆 seed；動態結果誠實保留未知 |
| Orbrisa 授權、私有實作與限制 | 完成既有 pinned 證據整理，未複製程式碼 |
| Simulator／Apple TV 執行驗收 | 不屬 Phase 0；均未執行，沒有實測 tvOS 版本 |

建議下一輪經確認後建立獨立 `experiments/WebKitRuntimePoC` 工程，與 `tvos/` 主工程和 MPV 完全隔離。順序為 framework load → view creation → HTTPS → JS／DOM → UserScript → message handler → Cookie → localStorage → Fetch → XHR → cleanup。每項分別記錄 Simulator／真機、OS build、裝置、Debug／Release、簽署、entitlements、錯誤與額外私有依賴。

最基本 framework 載入或 view 建立失敗就停止其後相關 probes，先回報。不得自行加入系統類別 shim、私有儲存目錄或媒體開關。HTTP 和 MPV 仍繼續獨立發展。Phase 1 真機通過前不實施 Phase 2；通過基礎 probe 也不等於 CAPTCHA／所有來源通過。

## 9. 本工作項命令、檢查與交付

執行類型：唯讀 git／rg／sed／cat、原始資料閱讀與新增本報告；沒有 Xcode build、網站來源請求或 Runtime 測試。

代表性實際命令（多次 sed／rg 的範圍閱讀省略重複參數）：

```sh
git status --short
git branch --show-current
rg --files -uuu -g AGENTS.md -g '!\.git/**'
cat testdata/kazumi-seed-rules.json
sed -n '1,206p' ios/Runner/NativeApp/Features/Plugins/Engine/RuleEngine.swift
sed -n '17,160p' ios/Runner/NativeApp/Features/Plugins/Network/RuleHTTPClient.swift
sed -n '70,187p' ios/Runner/NativeApp/Features/WebView/VideoSourceWebView.swift
sed -n '412,498p' ios/Runner/NativeApp/Features/WebView/VideoSourceWebView.swift
rg -n 'includeCookies|prepareSearchRequest|prepareChapterRequest' ios/Runner/NativeApp/Features/Plugins/Engine/XPathRuleStrategy.swift
```

編譯／測試結果：本工作項沒有可回報的編譯、Simulator 或真機結果。文件中所有本地 source anchor 在交付前以檔案存在與行數界限檢查；seed JSON 可解析且只有一筆。此驗證只檢查文件參照與分類輸入，不驗證來源可用性。

本工作項交付只有 `docs/tvos/track-a-phase0.md`。Track B 另有獨立結果，不在此推論。下一階段等待使用者確認。
